import Foundation
import Network

/// A real HTTP listener on 127.0.0.1 (a random port), for the one case a `URLProtocol`
/// stub can't show: the loader's own session timeout. `GET /v1/stream` opens a stream with
/// client 7 and a blank keep-alive every half second; each `POST` is answered `postDelay`
/// seconds later, `sessions` for a `list` and `pong` for anything else.
final class LoopbackHarness: @unchecked Sendable {
  private let listener: NWListener
  private let postDelay: TimeInterval
  private let queue = DispatchQueue(label: "loopback-harness")
  private(set) var baseURL = URL(string: "http://127.0.0.1:1/")!

  private init(listener: NWListener, postDelay: TimeInterval) {
    self.listener = listener
    self.postDelay = postDelay
  }

  static func start(postDelay: TimeInterval) async throws -> LoopbackHarness {
    // Loopback only, so no firewall prompt for incoming connections.
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
    let listener = try NWListener(using: parameters)
    let harness = LoopbackHarness(listener: listener, postDelay: postDelay)
    listener.newConnectionHandler = { harness.accept($0) }
    let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
      let once = Locked(false)
      listener.stateUpdateHandler = { state in
        switch state {
        case .ready:
          if once.withLock({ let was = $0; $0 = true; return was }) { return }
          continuation.resume(returning: listener.port?.rawValue ?? 0)
        case .failed(let error):
          if once.withLock({ let was = $0; $0 = true; return was }) { return }
          continuation.resume(throwing: error)
        default: break
        }
      }
      listener.start(queue: harness.queue)
    }
    harness.baseURL = URL(string: "http://127.0.0.1:\(port)/")!
    return harness
  }

  func stop() { listener.cancel() }

  private func accept(_ connection: NWConnection) {
    connection.start(queue: queue)
    read(connection, so: Data())
  }

  /// Reads until the request is whole (headers, and a body ending in `}` for a POST).
  private func read(_ connection: NWConnection, so data: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [self] chunk, _, done, _ in
      var data = data
      if let chunk { data.append(chunk) }
      let text = String(decoding: data, as: UTF8.self)
      let headersEnd = text.contains("\r\n\r\n")
      if text.hasPrefix("GET ") && headersEnd {
        stream(connection)
      } else if text.hasPrefix("POST ") && headersEnd
        && text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("}")
      {
        post(connection, text)
      } else if !done {
        read(connection, so: data)
      }
    }
  }

  private func stream(_ connection: NWConnection) {
    let head = "HTTP/1.1 200 OK\r\nContent-Type: application/jsonl\r\nConnection: close\r\n\r\n"
    send(connection, head + FakeHarness.clientLine(7, resumed: false) + "\n", close: false)
    keepAlive(connection)
  }

  private func keepAlive(_ connection: NWConnection) {
    queue.asyncAfter(deadline: .now() + 0.5) { [self] in
      guard connection.state != .cancelled else { return }
      connection.send(
        content: Data("\n".utf8), completion: .contentProcessed { [self] error in
          if error == nil { keepAlive(connection) }
        })
    }
  }

  private func post(_ connection: NWConnection, _ text: String) {
    let req = text.range(of: #""req":"([^"]*)""#, options: .regularExpression)
      .map { String(text[$0]).dropFirst(7).dropLast() } ?? ""
    let body =
      text.contains(#""type":"list""#)
      ? #"{"type":"sessions","req":"\#(req)","sessions":[]}"# + "\n"
      : #"{"type":"pong","req":"\#(req)"}"# + "\n"
    let head =
      "HTTP/1.1 200 OK\r\nContent-Type: application/jsonl\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
    queue.asyncAfter(deadline: .now() + postDelay) { [self] in
      send(connection, head + body, close: true)
    }
  }

  private func send(_ connection: NWConnection, _ text: String, close: Bool) {
    connection.send(
      content: Data(text.utf8),
      completion: .contentProcessed { _ in if close { connection.cancel() } })
  }
}
