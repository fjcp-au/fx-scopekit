import Foundation
import MacroHarness
import Testing

/// The typed calls that replaced raw lines, and the lines that frame an HTTP stream
/// (code split D, piece 6).
struct CallsTests {
  /// A client whose transport answers each request with `text`, `REQ` standing for its
  /// `req`, or fails it with `failing`.
  private func client(_ text: String, failing: String? = nil) -> HarnessClient {
    let transport = DecideTests.Answering { req in
      if let failing { return .failed(failing) }
      return HarnessMessage(line: text.replacingOccurrences(of: "REQ", with: req)).map { .reply($0) }
        ?? .failed("unreadable")
    }
    return HarnessClient(transport: transport, deliver: { _ in })
  }

  // MARK: Calls

  @Test func sessionsAreListed() async {
    let c = client(
      #"{"type":"sessions","req":"REQ","sessions":[{"session":"s1","kind":"agent","location":"ms","watchers":2,"pid":4242,"summary":{"state":"waiting","activity":"question","title":"tabs"}}]}"#
    )
    guard case .success(let list) = await c.sessions() else {
      Issue.record("not listed")
      return
    }
    #expect(list.map(\.session) == ["s1"])
  }

  @Test func theListRefusedOrUnreachedIsAFailureWithItsWords() async {
    let refused = client(#"{"type":"error","req":"REQ","message":"no"}"#)
    #expect(await refused.sessions() == .failure(HarnessCallFailure(message: "no")))
    let unreached = client("", failing: "offline")
    #expect(await unreached.sessions() == .failure(HarnessCallFailure(message: "offline")))
  }

  @Test func aRefusalKeepsItsReason() async {
    let line = #"{"type":"error","req":"REQ","message":"it has one","reason":"file-has-conversation"}"#
    let expected = HarnessCallFailure(message: "it has one", reason: "file-has-conversation")
    #expect(await client(line).sessions() == .failure(expected))
    #expect(await client(line).microspaces() == .failure(expected))
    #expect(await client(line).conversations() == .failure(expected))
    #expect(await client(line).addFolder(path: "a") == .failure(expected))
    #expect(await client(line).share(token: "t") == .failure(expected))
  }

  @Test func aRefusalWithNoReasonLeavesItNil() async {
    let line = #"{"type":"error","req":"REQ","message":"no"}"#
    #expect(await client(line).sessions() == .failure(HarnessCallFailure(message: "no")))
    if case .failure(let failure) = await client(line).addFolder(path: "a") {
      #expect(failure.message == "no")
      #expect(failure.reason == nil)
    } else {
      Issue.record("not refused")
    }
    // A failure that isn't a refusal has no reason either.
    if case .failure(let failure) = await client("", failing: "offline").sessions() {
      #expect(failure.reason == nil)
    }
  }

  @Test func aReasonThisBuildDoesNotKnowIsKept() async {
    let line = #"{"type":"error","req":"REQ","message":"no","reason":"some-new-code"}"#
    if case .failure(let failure) = await client(line).sessions() {
      #expect(failure.reason == "some-new-code")
      #expect(failure.message == "no")
    } else {
      Issue.record("not refused")
    }
  }

  @Test func theWrongAnswerIsAFailure() async {
    let c = client(#"{"type":"pong","req":"REQ"}"#)
    #expect(await c.sessions() == .failure(HarnessCallFailure(message: "unexpected answer to list")))
    #expect(
      failure(await c.focus(session: nil)) == HarnessCallFailure(message: "unexpected answer to focus"))
  }

  /// The failure a result carries; nil for a success.
  private func failure(_ result: Result<Void, HarnessCallFailure>) -> HarnessCallFailure? {
    if case .failure(let failure) = result { return failure }
    return nil
  }

  @Test func pushRegisterAndUnregisterAndFocusAreAnsweredBySuccess() async {
    #expect(
      failure(
        await client(#"{"type":"push-registered","req":"REQ"}"#)
          .pushRegister(token: "ab12", environment: "sandbox")) == nil)
    #expect(
      failure(
        await client(#"{"type":"push-unregistered","req":"REQ"}"#).pushUnregister(token: "ab12"))
        == nil)
    #expect(
      failure(
        await client(#"{"type":"focused","req":"REQ","session":"s1"}"#).focus(session: "s1")) == nil)
  }

  @Test func aPushRefusalIsAFailure() async {
    let c = client(#"{"type":"error","req":"REQ","message":"push is off"}"#)
    #expect(
      failure(await c.pushRegister(token: "ab12", environment: "production"))
        == HarnessCallFailure(message: "push is off"))
  }

  // MARK: Stream lines

  @Test func theClientLineGivesTheIdAndWhetherItResumed() {
    #expect(
      HarnessStreamLine.Client(line: #"{"type":"client","client":7,"resumed":false}"#)
        == .init(id: 7, resumed: false))
    #expect(
      HarnessStreamLine.Client(line: #"{"type":"client","client":9,"resumed":true}"#)
        == .init(id: 9, resumed: true))
    #expect(
      HarnessStreamLine.Client(line: #"{"type":"client","client":9}"#) == .init(id: 9, resumed: false))
    #expect(HarnessStreamLine.Client(line: #"{"type":"client"}"#) == nil)
    #expect(HarnessStreamLine.Client(line: #"{"type":"hello","client":9}"#) == nil)
    #expect(HarnessStreamLine.Client(line: "nonsense") == nil)
  }

  @Test func theClientLineCarriesHowAResumedStreamWasCaughtUp() {
    func client(_ tail: String) -> HarnessStreamLine.Client? {
      HarnessStreamLine.Client(line: #"{"type":"client","client":9,"resumed":true"# + tail + "}")
    }
    #expect(client(#","caught_up":"queued""#)?.caughtUp == .queued)
    #expect(client(#","caught_up":"replay""#)?.caughtUp == .replay)
    #expect(client(#","caught_up":"later""#)?.caughtUp == .other("later"))
    #expect(client("")?.caughtUp == nil)
    #expect(client(#","caught_up":3"#)?.caughtUp == nil)
  }

  @Test func everyLineButTheHarnessHelloCountsTowardsResume() {
    #expect(!HarnessStreamLine.countsTowardsResume(#"{"type":"hello","protocol":2}"#))
    #expect(HarnessStreamLine.countsTowardsResume(#"{"type":"pong"}"#))
    // A session event whose payload is MICA's own hello counts.
    #expect(
      HarnessStreamLine.countsTowardsResume(
        #"{"type":"event","session":"s1","payload":"{\"type\":\"hello\"}"}"#))
  }

  @Test func anOutputTicksLineIsNotNumberedSoItDoesNotCountTowardsResume() {
    #expect(!HarnessStreamLine.countsTowardsResume(#"{"sessions":["s1","s2"],"type":"output-ticks"}"#))
    #expect(!HarnessStreamLine.countsTowardsResume(#"{"type":"output-ticks","sessions":["s1"]}"#))
    // A session event counts, even when its payload holds the text `output-ticks`.
    #expect(
      HarnessStreamLine.countsTowardsResume(
        #"{"type":"event","session":"s1","payload":"{\"type\":\"output-ticks\"}"}"#))
    #expect(
      HarnessStreamLine.countsTowardsResume(
        #"{"type":"event","session":"s1","payload":"say output-ticks"}"#))
    #expect(HarnessStreamLine.countsTowardsResume(#"{"type":"watching-output-ticks","req":"t1"}"#))
  }
}

struct OutputTicksWireTests {
  @Test func theRequestIsTheWatchLine() {
    #expect(HarnessRequest.watchOutputTicks.wireLine(req: "t1")
        == #"{"req":"t1","type":"watch-output-ticks"}"#)
    #expect(HarnessRequest.watchOutputTicks.session == nil)
  }

  @Test func theAnswerEchoesTheRequest() {
    let message = HarnessMessage(line: #"{"type":"watching-output-ticks","req":"t1"}"#)
    #expect(message == .watchingOutputTicks(req: "t1"))
    #expect(message?.req == "t1")
  }

  @Test func aTickNamesTheSessionsThatWroteOutput() {
    let message = HarnessMessage(line: #"{"type":"output-ticks","sessions":["s1","s2"]}"#)
    #expect(message == .outputTicks(sessions: ["s1", "s2"]))
    #expect(message?.req == nil)
    #expect(message?.session == nil)
  }

  final class Written: @unchecked Sendable { var count = 0 }

  private func client(features: String, written: Written) -> HarnessClient {
    let transport = DecideTests.Answering { req in
      written.count += 1
      return HarnessMessage(line: #"{"type":"watching-output-ticks","req":"\#(req)"}"#).map {
        .reply($0)
      } ?? .failed("unreadable")
    }
    let client = HarnessClient(transport: transport, deliver: { _ in })
    client.receive(
      line:
        #"{"type":"hello","protocol":1,"version":"1.150.0","kinds":["agent"],"root":"/r","client":1,"features":\#(features)}"#
    )
    return client
  }

  @Test func withoutTheFeatureNothingIsSent() async {
    let written = Written()
    let old = client(features: #"["restart-agent"]"#, written: written)
    #expect(!old.canWatchOutputTicks)
    if case .failure(let failure) = await old.watchOutputTicks() {
      #expect(failure.message == "the hub does not offer output ticks")
    } else {
      Issue.record("an old hub offers no output ticks")
    }
    #expect(written.count == 0)
  }

  @Test func withTheFeatureTheAskIsAnswered() async {
    let written = Written()
    let hub = client(features: #"["output-ticks"]"#, written: written)
    #expect(hub.canWatchOutputTicks)
    if case .failure = await hub.watchOutputTicks() {
      Issue.record("a watching-output-ticks answer is a success")
    }
    #expect(written.count == 1)
  }

  @Test func aTickKeepsItsSessionsWhenOneEntryIsNotAString() {
    #expect(
      HarnessMessage(line: #"{"type":"output-ticks","sessions":["s1",7,"s2"]}"#)
        == .outputTicks(sessions: ["s1", "s2"]))
  }

  @Test func aTickWithoutItsListIsSkipped() {
    #expect(HarnessMessage(line: #"{"type":"output-ticks"}"#) == .unknown(type: "output-ticks"))
    #expect(HarnessMessage(line: #"{"type":"output-ticks","sessions":"s1"}"#) == .unknown(type: "output-ticks"))
  }
}
