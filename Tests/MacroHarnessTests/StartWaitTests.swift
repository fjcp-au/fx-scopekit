import Foundation
import Testing

@testable import MacroHarness

/// A request that starts or joins a session waits for the harness's answer (up to
/// `startTimeout`); every other request keeps `requestTimeout` (023328).
struct StartWaitTests {
  /// The `type` the encoder writes for each kind in `startOrJoinKinds`, so a renamed case
  /// fails here. A kind added in maha's `protocol.md` is not caught here, only by maha's test.
  @Test func theStartOrJoinKindsAreTheTypesTheEncoderWrites() {
    let requests: [HarnessRequest] = [
      .start(kind: "agent", location: "ms"), .attach(session: "s1"), .scratchNew(),
      .scratchNoteNew,
    ]
    let types = Set(requests.map { Self.type(of: $0.wireLine(req: nil)) })
    #expect(types == HTTPHarnessTransport.startOrJoinKinds)
  }

  @Test func eachStartOrJoinRequestIsRecognizedAndOthersAreNot() {
    for request in [
      HarnessRequest.start(kind: "agent", location: "ms"), .attach(session: "s1"),
      .scratchNew(), .scratchNoteNew,
    ] {
      #expect(HTTPHarnessTransport.startsOrJoins(request.wireLine(req: nil)))
    }
    for request in [HarnessRequest.list, .ping, .stop(session: "s1")] {
      #expect(!HTTPHarnessTransport.startsOrJoins(request.wireLine(req: nil)))
    }
    #expect(!HTTPHarnessTransport.startsOrJoins("not json"))
  }

  @Test func theStartWaitIsLongerThanTheOrdinaryOne() {
    #expect(HTTPHarnessTransport.startTimeout > 600)
    #expect(HTTPHarnessTransport.startTimeout > HTTPHarnessTransport.requestTimeout)
  }

  // MARK: Behavior, scaled: the ordinary wait 1 s, the start wait 3 s, the answer at 2 s

  /// A connected transport and its client, against a fake that answers after `delay`.
  private func connected(
    delay: TimeInterval, extraStreamLines: [String] = []
  ) async -> (HTTPHarnessTransport, HarnessClient, Task<Void, Never>, FakeHarness) {
    let fake = FakeHarness()
    fake.streams = [
      .init(
        status: 200, lines: [FakeHarness.clientLine(7, resumed: false)] + extraStreamLines,
        stayOpen: true)
    ]
    fake.reply = { body in
      let (req, type, _) = FakeHarness.request(body)
      let line = type == "list" ? #"{"type":"sessions","req":"\#(req)","sessions":[]}"# : #"{"type":"pong","req":"\#(req)"}"#
      return .init(status: 200, lines: [line], delay: delay)
    }
    let transport = HTTPHarnessTransport(
      baseURL: fake.baseURL, token: "tok", session: fake.session, firstPause: .seconds(1),
      longestPause: .seconds(1), sleep: { try? await Task.sleep(for: $0) }, startTimeout: 3,
      requestTimeout: 1)
    let run = Task { await transport.run { _ in } }
    _ = await eventually { transport.client == 7 }
    return (transport, HarnessClient(transport: transport) { _ in }, run, fake)
  }

  /// A real listener and a real `URLSession` whose own wait is 1 s: only the real loader
  /// applies the session's cap, so this fails if a start is posted on the given session.
  @Test func aStartAnsweredAfterTheSessionsOwnWaitStillSucceeds() async throws {
    let harness = try await LoopbackHarness.start(postDelay: 2)
    defer { harness.stop() }
    let (transport, client, run) = connectedLoopback(harness)
    #expect(await eventually(timeout: .seconds(5)) { transport.client == 7 })
    let reply = await client.request(.start(kind: "agent", location: "ms"))
    if case .error(_, _, let message, _) = reply {
      Issue.record("a start waits for the harness, got an error: \(message)")
    }
    run.cancel()
  }

  @Test func aListAgainstTheSameListenerFailsAtTheSessionsWait() async throws {
    let harness = try await LoopbackHarness.start(postDelay: 2)
    defer { harness.stop() }
    let (transport, client, run) = connectedLoopback(harness)
    #expect(await eventually(timeout: .seconds(5)) { transport.client == 7 })
    let reply = await client.request(.list)
    if case .error = reply {} else { Issue.record("a list gives up at the ordinary wait, got \(reply)") }
    run.cancel()
  }

  private func connectedLoopback(
    _ harness: LoopbackHarness
  ) -> (HTTPHarnessTransport, HarnessClient, Task<Void, Never>) {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 1
    let transport = HTTPHarnessTransport(
      baseURL: harness.baseURL, token: "tok", session: URLSession(configuration: configuration),
      firstPause: .seconds(1), longestPause: .seconds(1),
      sleep: { try? await Task.sleep(for: $0) }, startTimeout: 3, requestTimeout: 1)
    let run = Task { await transport.run { _ in } }
    return (transport, HarnessClient(transport: transport) { _ in }, run)
  }

  /// Models the request's own timeout only (the stub gets no session cap); the test above
  /// covers the session's.
  @Test func aListAnsweredAfterTheRequestsWaitFails() async {
    let (_, client, run, _) = await connected(delay: 2)
    let reply = await client.request(.list)
    guard case .error = reply else {
      Issue.record("a list gives up at the ordinary wait, got \(reply)")
      run.cancel()
      return
    }
    run.cancel()
  }

  @Test func aStreamLineForAnUnknownRequestTagLeavesTheConnectionAlone() async {
    let late = #"{"type":"session-started","req":"http-99","session":"s9","kind":"agent","location":"ms"}"#
    let (transport, client, run, _) = await connected(delay: 0, extraStreamLines: [late])
    #expect(transport.client == 7)
    let reply = await client.request(.ping)
    if case .pong = reply {} else { Issue.record("expected pong after the stray line, got \(reply)") }
    #expect(transport.client == 7)
    run.cancel()
  }

  private static func type(of line: String) -> String {
    let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
    return object?["type"] as? String ?? ""
  }
}
