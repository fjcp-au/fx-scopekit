import Foundation
import Testing

@testable import MacroHarness

/// The HTTP transport against a pretend harness (`FakeHarness`, no port bound): the
/// stream's first line, blank keep-alives, resuming after a drop, refusals, ordered
/// requests, the back-off, moving to another harness (`retarget`), and the pairing probe.
struct HTTPHarnessTransportTests {
  typealias Event = HTTPHarnessTransport.StreamEvent

  private func transport(_ fake: FakeHarness, token: String = "tok") -> HTTPHarnessTransport {
    HTTPHarnessTransport(baseURL: fake.baseURL, token: token, session: fake.session)
  }

  /// A transport that never waits out a back-off: it records the pauses it was asked for.
  private func hurrying(
    _ fake: FakeHarness, pauses: Locked<[Duration]>
  ) -> HTTPHarnessTransport {
    HTTPHarnessTransport(
      baseURL: fake.baseURL, token: "tok", session: fake.session,
      firstPause: HTTPHarnessTransport.firstBackoff, longestPause: HTTPHarnessTransport.maxBackoff,
      sleep: { pause in pauses.withLock { $0.append(pause) } })
  }

  /// Runs the stream until `count` events have come (or `timeout`), then stops it.
  private func events(
    _ transport: HTTPHarnessTransport, count: Int, timeout: Duration = .seconds(6)
  ) async -> [Event] {
    let (stream, continuation) = AsyncStream.makeStream(of: Event.self)
    let run = Task {
      await transport.run { continuation.yield($0) }
      continuation.finish()
    }
    let timer = Task {
      try? await Task.sleep(for: timeout)
      continuation.finish()
    }
    var got: [Event] = []
    for await event in stream {
      got.append(event)
      if got.count == count { break }
    }
    run.cancel()
    timer.cancel()
    return got
  }

  /// A stream left running, with the events it has had so far.
  private final class Running: @unchecked Sendable {
    let events = Locked<[Event]>([])
    private var task: Task<Void, Never>?

    init(_ transport: HTTPHarnessTransport) {
      let events = events
      task = Task {
        await transport.run { event in events.withLock { $0.append(event) } }
      }
    }

    var all: [Event] { events.current }
    func stop() { task?.cancel() }
  }

  private static let started = #"{"type":"session-started","session":"s1","kind":"agent","location":"ms"}"#

  // MARK: The stream

  @Test func theStreamOpensWithItsClientThenHandsOnEveryLineButBlankOnes() async {
    let fake = FakeHarness()
    fake.streams = [
      .init(
        status: 200,
        lines: [FakeHarness.clientLine(7, resumed: false), "", FakeHarness.hello, "  ", Self.started],
        stayOpen: true)
    ]
    let transport = transport(fake)
    let got = await events(transport, count: 3)
    #expect(got == [.opened(client: 7, resumed: false), .line(FakeHarness.hello), .line(Self.started)])
    #expect(transport.client == 7)
    let first = fake.seen.first
    #expect(first?.method == "GET")
    #expect(first?.path == "/v1/stream")
    #expect(first?.query == nil, "a new client names none")
    #expect(first?.authorization == "Bearer tok")
  }

  @Test func aDroppedStreamReopensAsTheSameClient() async {
    let fake = FakeHarness()
    fake.streams = [
      .init(status: 200, lines: [FakeHarness.clientLine(7, resumed: false), FakeHarness.hello]),
      .init(status: 200, lines: [FakeHarness.clientLine(7, resumed: true)], stayOpen: true),
    ]
    let pauses = Locked<[Duration]>([])
    let got = await events(hurrying(fake, pauses: pauses), count: 4)
    #expect(got.count == 4)
    #expect(got.first == .opened(client: 7, resumed: false))
    if case .dropped = got[2] {} else { Issue.record("expected a drop, got \(got[2])") }
    #expect(got.last == .opened(client: 7, resumed: true))
    #expect(fake.streamQueries == [nil, "client=7"])
  }

  @Test(arguments: [("queued", HarnessStreamLine.CaughtUp.queued), ("replay", .replay)])
  func theOpenedEventCarriesHowTheStreamWasCaughtUp(
    word: String, expected: HarnessStreamLine.CaughtUp
  ) async {
    let fake = FakeHarness()
    fake.streams = [
      .init(status: 200, lines: [FakeHarness.clientLine(7, resumed: true, caughtUp: word)])
    ]
    let got = await events(hurrying(fake, pauses: Locked([])), count: 1)
    #expect(got == [.opened(client: 7, resumed: true, caughtUp: expected)])
  }

  @Test func theOpenedEventHasNoCaughtUpWhenTheLineHasNone() async {
    let fake = FakeHarness()
    fake.streams = [.init(status: 200, lines: [FakeHarness.clientLine(7, resumed: true)])]
    let got = await events(hurrying(fake, pauses: Locked([])), count: 1)
    #expect(got == [.opened(client: 7, resumed: true, caughtUp: nil)])
  }

  @Test func aReopenedStreamSaysHowManyLinesTheClientHad() async {
    let fake = FakeHarness()
    fake.streams = [
      .init(status: 200, lines: [FakeHarness.clientLine(7, resumed: false), FakeHarness.hello]),
      .init(status: 200, lines: [FakeHarness.clientLine(7, resumed: true)], stayOpen: true),
    ]
    let transport = hurrying(fake, pauses: Locked([]))
    let (stream, continuation) = AsyncStream.makeStream(of: Event.self)
    let run = Task {
      await transport.run(received: { 5 }) { continuation.yield($0) }
      continuation.finish()
    }
    var opened = 0
    for await event in stream {
      if case .opened = event { opened += 1 }
      if opened == 2 { break }
    }
    run.cancel()
    #expect(fake.streamQueries == [nil, "client=7&received=5"])
  }

  @Test func aStreamWithoutItsClientLineHandsOnNothing() async {
    let fake = FakeHarness()
    fake.streams = [.init(status: 200, lines: [FakeHarness.hello], stayOpen: true)]
    let transport = transport(fake)
    let got = await events(transport, count: 1, timeout: .milliseconds(500))
    #expect(got.isEmpty)
    #expect(transport.client == nil)
  }

  @Test(arguments: [
    (401, HTTPHarnessTransport.Refusal.unauthorized),
    (404, .notHarness),
  ])
  func aRefusedStreamStopsForGood(status: Int, refusal: HTTPHarnessTransport.Refusal) async {
    let fake = FakeHarness()
    fake.streams = [.init(status: status)]
    let got = await events(transport(fake), count: 2, timeout: .seconds(2))
    #expect(got == [.refused(refusal)], "no retry after a refusal")
    #expect(fake.seen.count == 1)
  }

  @Test func anotherStatusIsADropAndRetried() async {
    let fake = FakeHarness()
    fake.streams = [
      .init(status: 500),
      .init(status: 200, lines: [FakeHarness.clientLine(3, resumed: false)], stayOpen: true),
    ]
    let got = await events(hurrying(fake, pauses: Locked([])), count: 2)
    #expect(got.count == 2)
    if case .dropped(let why) = got.first { #expect(why.contains("500")) }
    #expect(got.last == .opened(client: 3, resumed: false))
  }

  // MARK: Back-off

  @Test func theBackOffDoublesToItsLimit() async {
    let fake = FakeHarness()
    var streams = Array(repeating: FakeHarness.Response(status: 500), count: 6)
    streams.append(
      .init(status: 200, lines: [FakeHarness.clientLine(3, resumed: false)], stayOpen: true))
    fake.streams = streams
    let pauses = Locked<[Duration]>([])
    let got = await events(hurrying(fake, pauses: pauses), count: 7)
    #expect(got.last == .opened(client: 3, resumed: false))
    #expect(pauses.current == [.seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(15), .seconds(15)])
  }

  @Test func anOpenedStreamStartsTheBackOffOver() async {
    let fake = FakeHarness()
    fake.streams = [
      .init(status: 500),
      .init(status: 500),
      .init(status: 200, lines: [FakeHarness.clientLine(3, resumed: false)]),  // then closes
      .init(status: 500),
      .init(status: 200, lines: [FakeHarness.clientLine(3, resumed: true)], stayOpen: true),
    ]
    let pauses = Locked<[Duration]>([])
    let got = await events(hurrying(fake, pauses: pauses), count: 6)
    #expect(got.last == .opened(client: 3, resumed: true))
    #expect(pauses.current == [.seconds(1), .seconds(2), .seconds(1), .seconds(2)])
  }

  // MARK: Requests

  @Test func aRequestBeforeTheStreamOpensFails() async {
    let fake = FakeHarness()
    let client = HarnessClient(transport: transport(fake)) { _ in }
    let reply = await client.request(.ping)
    guard case .error(_, _, let message, _) = reply else {
      Issue.record("expected an error, got \(reply)")
      return
    }
    #expect(message.contains("Not connected"))
    #expect(fake.seen.isEmpty)
  }

  @Test func aRequestIsPostedForItsClientAndItsReplyComesBackInTheResponse() async {
    let fake = FakeHarness()
    fake.streams = [
      .init(status: 200, lines: [FakeHarness.clientLine(7, resumed: false)], stayOpen: true)
    ]
    fake.reply = { body in
      let (req, _, _) = FakeHarness.request(body)
      return .init(status: 200, lines: [#"{"type":"pong","req":"\#(req)"}"#])
    }
    let transport = transport(fake)
    let running = Running(transport)
    #expect(await eventually { transport.client == 7 })
    let client = HarnessClient(transport: transport) { _ in }
    let reply = await client.request(.ping)
    #expect(reply.req != nil)
    if case .pong = reply {} else { Issue.record("expected pong, got \(reply)") }
    let post = fake.seen.first { $0.method == "POST" }
    #expect(post?.path == "/v1/request")
    #expect(post?.query == "client=7")
    #expect(post?.authorization == "Bearer tok")
    #expect(post.map { FakeHarness.request($0.body).type } == "ping")
    running.stop()
  }

  @Test func anInputThatWentThroughIsQuietAndARefusedOneIsHeard() async {
    let fake = FakeHarness()
    fake.streams = [
      .init(status: 200, lines: [FakeHarness.clientLine(2, resumed: false)], stayOpen: true)
    ]
    fake.reply = { body in
      let (req, _, object) = FakeHarness.request(body)
      let payload = object["payload"] as? [String: Any]
      if payload?["text"] as? String == "late" {
        return .init(
          status: 200,
          lines: [#"{"type":"error","req":"\#(req)","session":"s1","message":"the `prompt` gate was already answered"}"#])
      }
      return .init(status: 204)
    }
    let transport = transport(fake)
    let running = Running(transport)
    #expect(await eventually { transport.client == 2 })
    let refusals = Locked<[String]>([])
    let client = HarnessClient(transport: transport) { _ in }
    client.sendInput(session: "s1", payload: #"{"type":"line","text":"first"}"#) { message in
      refusals.withLock { $0.append("first: \(message)") }
    }
    client.sendInput(session: "s1", payload: #"{"type":"line","text":"late"}"#) { message in
      refusals.withLock { $0.append("late: \(message)") }
    }
    #expect(await eventually { !refusals.current.isEmpty })
    await transport.inputsSettled()
    #expect(refusals.current == ["late: the `prompt` gate was already answered"])
    running.stop()
  }

  @Test func inputsGoUpInTheOrderTypedWhileOtherRequestsDontWait() async {
    let fake = FakeHarness()
    fake.streams = [
      .init(status: 200, lines: [FakeHarness.clientLine(2, resumed: false)], stayOpen: true)
    ]
    fake.reply = { body in
      let (req, type, object) = FakeHarness.request(body)
      let payload = object["payload"] as? [String: Any]
      if type == "ping" { return .init(status: 200, lines: [#"{"type":"pong","req":"\#(req)"}"#]) }
      // The first keystroke is slow to be answered; the rest mustn't overtake it.
      return .init(status: 204, delay: payload?["data"] as? String == "YQ==" ? 0.3 : 0)
    }
    let transport = transport(fake)
    let running = Running(transport)
    #expect(await eventually { transport.client == 2 })
    let client = HarnessClient(transport: transport) { _ in }
    for key in ["a", "b", "c", "d"] {
      client.sendInput(session: "s1", payload: #"{"type":"input","data":"\#(Data(key.utf8).base64EncodedString())"}"#)
    }
    let pong = await client.request(.ping)
    if case .pong = pong {} else { Issue.record("a request doesn't queue behind the inputs, got \(pong)") }
    await transport.inputsSettled()
    let typed = fake.seen.compactMap { seen -> String? in
      let object = FakeHarness.request(seen.body).object
      guard let data = (object["payload"] as? [String: Any])?["data"] as? String else { return nil }
      return Data(base64Encoded: data).map { String(decoding: $0, as: UTF8.self) }
    }
    #expect(typed == ["a", "b", "c", "d"])
    running.stop()
  }

  @Test(arguments: [
    (409, "reconnecting"),
    (503, "dropped this client"),
    (504, "didn't answer in time"),
    (401, "pair with it again"),
  ])
  func aRefusedRequestIsExplained(status: Int, words: String) {
    let body = Data(#"{"type":"error","message":"no stream for client 7"}"#.utf8)
    guard case .failed(let message) = HTTPHarnessTransport.answer(status: status, body: body)
    else {
      Issue.record("expected a failure")
      return
    }
    #expect(message.contains(words))
    #expect(message.contains("no stream for client 7") == (status != 401))
  }

  @Test func aReplyThatIsntProtocolIsAFailure() {
    let answer = HTTPHarnessTransport.answer(status: 200, body: Data("<html>".utf8))
    guard case .failed = answer else {
      Issue.record("expected a failure, got \(answer)")
      return
    }
  }

  @Test func noContentMeansTheInputWentThrough() {
    #expect(HTTPHarnessTransport.answer(status: 204, body: Data()) == .accepted)
  }

  @Test func theWordsForAFailureNeverCarryTheToken() async {
    let fake = FakeHarness()
    fake.streams = [.init(status: 401)]
    let secret = "s3cret-token-value"
    let got = await events(transport(fake, token: secret), count: 2, timeout: .seconds(2))
    #expect(!"\(got)".contains(secret))
    #expect(!HTTPHarnessTransport.statusMessage(401, detail: secret).contains(secret))
    let failure = HTTPHarnessTransport.describe(URLError(.cannotConnectToHost))
    #expect(!failure.contains(secret))
  }

  // MARK: Moving to another harness

  @Test func retargetMovesTheOpenStreamToTheNewHarnessAsANewClient() async {
    let old = FakeHarness()
    let new = FakeHarness()
    old.streams = [
      .init(status: 200, lines: [FakeHarness.clientLine(7, resumed: false)], stayOpen: true)
    ]
    new.streams = [
      .init(status: 200, lines: [FakeHarness.clientLine(4, resumed: false)], stayOpen: true)
    ]
    let transport = transport(old)
    let running = Running(transport)
    #expect(await eventually { transport.client == 7 })
    transport.retarget(baseURL: new.baseURL, token: "fresh")
    #expect(await eventually { running.all.count >= 3 })
    running.stop()
    #expect(running.all == [
      .opened(client: 7, resumed: false), .dropped("Moved to another harness."),
      .opened(client: 4, resumed: false),
    ])
    #expect(transport.client == 4)
    #expect(transport.baseURL == new.baseURL)
    #expect(old.streamQueries == [nil], "the old harness is not asked again")
    #expect(new.streamQueries == [nil], "the new harness is met as a new client")
    #expect(new.seen.first?.authorization == "Bearer fresh")
  }

  @Test func retargetEndsABackOffPauseAtOnce() async {
    let old = FakeHarness()
    let new = FakeHarness()
    old.streams = [.init(status: 500)]
    new.streams = [
      .init(status: 200, lines: [FakeHarness.clientLine(4, resumed: false)], stayOpen: true)
    ]
    let transport = HTTPHarnessTransport(
      baseURL: old.baseURL, token: "tok", session: old.session,
      firstPause: .seconds(60), longestPause: .seconds(60),
      sleep: { try? await Task.sleep(for: $0) })
    let running = Running(transport)
    #expect(await eventually { running.all.count >= 1 })  // dropped, now in its pause
    transport.retarget(baseURL: new.baseURL, token: "fresh")
    #expect(await eventually(timeout: .seconds(3)) { transport.client == 4 })
    running.stop()
    #expect(running.all.last == .opened(client: 4, resumed: false))
    #expect(old.streamQueries.count == 1)
  }

  @Test func retargetToTheSameHarnessChangesNothing() async {
    let fake = FakeHarness()
    fake.streams = [
      .init(status: 200, lines: [FakeHarness.clientLine(7, resumed: false)], stayOpen: true)
    ]
    let transport = transport(fake)
    let running = Running(transport)
    #expect(await eventually { transport.client == 7 })
    transport.retarget(baseURL: fake.baseURL, token: "tok")
    try? await Task.sleep(for: .milliseconds(200))
    running.stop()
    #expect(transport.client == 7)
    #expect(running.all == [.opened(client: 7, resumed: false)])
    #expect(fake.streamQueries == [nil])
  }

  @Test func aNewTokenForTheSameAddressIsAnotherTarget() async {
    let fake = FakeHarness()
    fake.streams = [
      .init(status: 200, lines: [FakeHarness.clientLine(7, resumed: false)], stayOpen: true),
      .init(status: 200, lines: [FakeHarness.clientLine(8, resumed: false)], stayOpen: true),
    ]
    let transport = transport(fake)
    let running = Running(transport)
    #expect(await eventually { transport.client == 7 })
    transport.retarget(baseURL: fake.baseURL, token: "new")
    #expect(await eventually { transport.client == 8 })
    running.stop()
    let streams = fake.seen.filter { $0.path == "/v1/stream" }
    #expect(streams.map(\.authorization) == ["Bearer tok", "Bearer new"])
    #expect(streams.map(\.query) == [nil, nil])
  }

  @Test func aStreamThatWasRefusedRunsAgainAtANewTarget() async {
    let old = FakeHarness()
    let new = FakeHarness()
    old.streams = [.init(status: 401)]
    new.streams = [
      .init(status: 200, lines: [FakeHarness.clientLine(4, resumed: false)], stayOpen: true)
    ]
    let transport = transport(old)
    #expect(await events(transport, count: 2, timeout: .seconds(2)) == [.refused(.unauthorized)])
    transport.retarget(baseURL: new.baseURL, token: "fresh")
    #expect(await events(transport, count: 1) == [.opened(client: 4, resumed: false)])
    #expect(new.seen.first?.authorization == "Bearer fresh")
  }

  @Test func aRequestAfterARetargetGoesToTheNewHarnessWithItsClient() async {
    let old = FakeHarness()
    let new = FakeHarness()
    old.streams = [
      .init(status: 200, lines: [FakeHarness.clientLine(7, resumed: false)], stayOpen: true)
    ]
    new.streams = [
      .init(status: 200, lines: [FakeHarness.clientLine(4, resumed: false)], stayOpen: true)
    ]
    new.reply = { body in
      let (req, _, _) = FakeHarness.request(body)
      return .init(status: 200, lines: [#"{"type":"pong","req":"\#(req)"}"#])
    }
    let transport = transport(old)
    let running = Running(transport)
    #expect(await eventually { transport.client == 7 })
    transport.retarget(baseURL: new.baseURL, token: "fresh")
    let client = HarnessClient(transport: transport) { _ in }
    #expect(await eventually { transport.client == 4 })
    let reply = await client.request(.ping)
    if case .pong = reply {} else { Issue.record("expected pong, got \(reply)") }
    running.stop()
    #expect(old.seen.filter { $0.method == "POST" }.isEmpty)
    let post = new.seen.first { $0.method == "POST" }
    #expect(post?.query == "client=4")
    #expect(post?.authorization == "Bearer fresh")
  }

  // MARK: Leaving and probing

  @Test func leavingDeletesTheStream() async {
    let fake = FakeHarness()
    fake.streams = [
      .init(status: 200, lines: [FakeHarness.clientLine(5, resumed: false)], stayOpen: true)
    ]
    let transport = transport(fake)
    let running = Running(transport)
    #expect(await eventually { transport.client == 5 })
    running.stop()
    await transport.leave()
    let delete = fake.seen.first { $0.method == "DELETE" }
    #expect(delete?.path == "/v1/stream")
    #expect(delete?.query == "client=5")
    #expect(transport.client == nil)
  }

  @Test func theProbeFindsAHarnessAndLeavesNoClientBehind() async {
    let fake = FakeHarness()
    fake.streams = [
      .init(
        status: 200, lines: [FakeHarness.clientLine(11, resumed: false), FakeHarness.hello],
        stayOpen: true)
    ]
    let result = await HTTPHarnessTransport.probe(
      baseURL: fake.baseURL, token: "tok", session: fake.session)
    #expect(result == .harness)
    #expect(fake.seen.contains { $0.method == "DELETE" && $0.query == "client=11" })
  }

  @Test(arguments: [
    (404, HTTPHarnessTransport.ProbeResult.notHarness),
    (401, .unauthorized),
  ])
  func theProbeTellsOtherAnswersApart(status: Int, result: HTTPHarnessTransport.ProbeResult)
    async
  {
    let fake = FakeHarness()
    fake.streams = [.init(status: status)]
    #expect(
      await HTTPHarnessTransport.probe(baseURL: fake.baseURL, token: "t", session: fake.session)
        == result)
  }
}
