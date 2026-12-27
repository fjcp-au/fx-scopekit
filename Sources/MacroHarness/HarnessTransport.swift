import Foundation

/// What carries a client's requests to its harness: stdio on the Mac (`HarnessLineWriter`,
/// inside `HarnessProcess`), HTTP from the phone (fx-macroharness 0.6.0's "Over the
/// network": `POST /v1/request`). Whatever reaches the client otherwise (the stream:
/// stdout, or `GET /v1/stream`) the transport hands to `HarnessClient.receive(line:)`,
/// and its end to `transportClosed()`.
public protocol HarnessTransport: Sendable {
  /// Sends one request: its wire line (without a newline) and the `req` it carries. A
  /// transport whose replies come back on the stream (stdio) never calls `answer`; one
  /// that answers each request on its own (an HTTP response) calls it once, with what
  /// came back.
  func send(
    line: String, req: String, answer: @escaping @Sendable (HarnessTransportAnswer) -> Void)
}

/// What a request-response transport got back for one request.
public enum HarnessTransportAnswer: Equatable, Sendable {
  /// The request's reply (a response body): it goes to the request's handler, or its
  /// refusal's, whatever `req` the line carries (an HTTP `401`'s error carries none).
  case reply(HarnessMessage)
  /// An `input` went through, with nothing to say (HTTP `204`): its refusal handler is
  /// let go.
  case accepted
  /// The request never reached the harness, or its answer couldn't be read; the request
  /// gets an `error` saying `message`.
  case failed(String)
}

/// The stream transport: each request is one line written to the harness (its stdin),
/// and its reply comes back among the lines read (its stdout).
public struct HarnessLineWriter: HarnessTransport {
  private let write: @Sendable (String) -> Void

  public init(write: @escaping @Sendable (String) -> Void) {
    self.write = write
  }

  public func send(
    line: String, req: String, answer: @escaping @Sendable (HarnessTransportAnswer) -> Void
  ) {
    write(line)
  }
}
