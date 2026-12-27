import Foundation


/// What a stream yields while an answer arrives.
public enum NanoStreamEvent: Equatable, Sendable {
  /// A piece of the answer's text.
  case text(String)
  /// The answer is complete: why it ended, and the usage when the provider reported it. Always the last event.
  case finished(NanoStopReason, NanoUsage?)
}


/// Knobs for one request.
public struct NanoOptions: Equatable, Sendable {
  /// The answer's token limit. Anthropic requires one (`defaultMaxTokens` when nil); an OpenAI-compatible request sends none when nil.
  public var maxTokens: Int?

  public static let defaultMaxTokens = 4096

  public init(maxTokens: Int? = nil) {
    self.maxTokens = maxTokens
  }
}


/// An HTTP response whose body arrives as lines.
public struct NanoHTTPResponse: Sendable {
  public var status: Int
  /// Header names in lower case.
  public var headers: [String: String]
  /// The body, a line at a time (empty lines may be left out). It throws if the connection breaks.
  public var lines: AsyncThrowingStream<String, Error>

  public init(status: Int, headers: [String: String] = [:], lines: AsyncThrowingStream<String, Error>) {
    self.status = status
    self.headers = headers
    self.lines = lines
  }
}


/// How the clients reach the network: a seam over `URLSession.bytes(for:)`, so tests can feed fixtures.
public protocol NanoTransport: Sendable {
  /// Sends the request and returns once the response head has arrived; the body streams in `lines`.
  func open(_ request: URLRequest) async throws -> NanoHTTPResponse
}


/// A value moved across a concurrency boundary on the caller's word that this is safe.
private struct UncheckedSendableBox<Value>: @unchecked Sendable {
  let value: Value
}


/// The real transport, over a `URLSession`.
public struct URLSessionNanoTransport: NanoTransport {
  private let session: URLSession

  public init(session: URLSession = .shared) {
    self.session = session
  }

  public func open(_ request: URLRequest) async throws -> NanoHTTPResponse {
    let (bytes, response) = try await session.bytes(for: request)
    let http = response as? HTTPURLResponse
    let headers = NanoHTTP.headers(of: http)
    let box = UncheckedSendableBox(value: bytes)
    let lines = AsyncThrowingStream<String, Error> { continuation in
      let task = Task {
        do {
          for try await line in box.value.lines { continuation.yield(line) }
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in task.cancel() }
    }
    return NanoHTTPResponse(status: http?.statusCode ?? 0, headers: headers, lines: lines)
  }
}


/// Helpers shared by the clients.
enum NanoHTTP {
  /// The most of a body read when it is only wanted for an error message.
  static let bodyLimit = 64 * 1024

  /// A response's headers with the names lowercased (`allHeaderFields` keeps the server's case).
  static func headers(of response: HTTPURLResponse?) -> [String: String] {
    var headers: [String: String] = [:]
    for (name, value) in response?.allHeaderFields ?? [:] {
      if let name = name as? String, let value = value as? String { headers[name.lowercased()] = value }
    }
    return headers
  }

  /// The whole body, as text.
  static func body(of response: NanoHTTPResponse) async throws -> String {
    var text = ""
    for try await line in response.lines {
      text += line + "\n"
      if text.utf8.count > bodyLimit { break }
    }
    return text
  }

  /// The body, or the error a non-success status stands for.
  static func successBody(
    _ response: NanoHTTPResponse, kind: NanoProviderKind, secret: String?
  ) async throws -> String {
    let text = try await body(of: response)
    guard (200..<300).contains(response.status) else {
      throw NanoErrorMapper.httpError(
        status: response.status, headers: response.headers, body: text, kind: kind, secret: secret)
    }
    return text
  }

  /// The key to send, or `noKey` when the provider needs one and there is none.
  static func resolveKey(_ apiKey: String?, for provider: NanoProvider) throws -> String? {
    let trimmed = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if !trimmed.isEmpty { return trimmed }
    if provider.requiresKey { throw NanoError.noKey }
    return nil
  }

  /// A stream that fails at once.
  static func failed(_ error: Error) -> AsyncThrowingStream<NanoStreamEvent, Error> {
    AsyncThrowingStream { continuation in continuation.finish(throwing: error) }
  }
}


/// Reads a provider's stream a line at a time and yields events. One per request.
protocol NanoStreamParser {
  /// The events one line gives.
  mutating func feed(_ line: String) throws -> [NanoStreamEvent]
  /// The events left when the stream ends.
  mutating func end() throws -> [NanoStreamEvent]
}


/// Server-sent events: a `data:` line carries a payload, and every other line is ignored (the payloads say what they are).
enum NanoSSE {
  static func payload(of line: String) -> String? {
    guard line.hasPrefix("data:") else { return nil }
    var rest = line.dropFirst("data:".count)
    if rest.first == " " { rest = rest.dropFirst() }
    return String(rest)
  }
}


/// Runs one streaming request: opens it, turns a refusal into an error, feeds the lines to a parser.
enum NanoStreamRunner {
  static func run(
    transport: any NanoTransport, request: URLRequest, kind: NanoProviderKind, secret: String?,
    makeParser: @escaping @Sendable () -> any NanoStreamParser
  ) -> AsyncThrowingStream<NanoStreamEvent, Error> {
    AsyncThrowingStream { continuation in
      let task = Task {
        do {
          let response = try await transport.open(request)
          guard (200..<300).contains(response.status) else {
            let body = try await NanoHTTP.body(of: response)
            throw NanoErrorMapper.httpError(
              status: response.status, headers: response.headers, body: body, kind: kind,
              secret: secret)
          }
          var parser = makeParser()
          var finished = false
          lines: for try await line in response.lines {
            for event in try parser.feed(line) {
              continuation.yield(event)
              if case .finished = event {
                finished = true
                break lines
              }
            }
          }
          if !finished && !Task.isCancelled {
            for event in try parser.end() {
              continuation.yield(event)
              if case .finished = event { finished = true }
            }
          }
          if Task.isCancelled {
            continuation.finish()
          } else if finished {
            continuation.finish()
          } else {
            throw NanoError.network("The connection closed before the answer was complete.")
          }
        } catch is CancellationError {
          continuation.finish()
        } catch let error as URLError where error.code == .cancelled {
          continuation.finish()
        } catch {
          continuation.finish(throwing: NanoErrorMapper.wrap(error, secret: secret))
        }
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }
}
