import Foundation
import MacroHarness
import Testing

/// `unpause`, `dismiss`, the summary's `can_unpause` and `dismissed`, and `push-register`'s
/// `features` (fx-macroharness's X3c, fx-agents-arch's `design-notifications-and-unpause.md`):
/// the lines as maha's report gives them.
struct UnpauseDismissTests {
  private func object(_ line: String) throws -> NSDictionary {
    try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? NSDictionary)
  }

  private static let helloWith =
    #"{"type":"hello","protocol":1,"version":"1.130.0","kinds":["agent"],"root":"/r","client":1,"features":["restart-agent","unpause","dismiss"]}"#
  private static let helloWithout =
    #"{"type":"hello","protocol":1,"version":"1.125.0","kinds":["agent"],"root":"/r","client":1,"features":["restart-agent"]}"#

  final class Written: @unchecked Sendable { var count = 0 }

  /// The failure a result carries; nil for a success.
  private func failure<T>(_ result: Result<T, HarnessCallFailure>) -> HarnessCallFailure? {
    if case .failure(let failure) = result { return failure }
    return nil
  }

  /// A client whose transport answers each request with `text` (`REQ` standing for its `req`),
  /// after `hello`; `written` counts the requests the transport got.
  private func client(hello: String?, answer text: String, written: Written = Written())
    -> HarnessClient
  {
    let transport = DecideTests.Answering { req in
      written.count += 1
      return HarnessMessage(line: text.replacingOccurrences(of: "REQ", with: req)).map {
        .reply($0)
      } ?? .failed("unreadable")
    }
    let client = HarnessClient(transport: transport, deliver: { _ in })
    if let hello { client.receive(line: hello) }
    return client
  }

  // MARK: The requests

  @Test func liftStopIsSentOnlyWhenSetOnTheThreeRequests() throws {
    #expect(
      try object(HarnessRequest.unpause(session: "s1", liftStop: true).wireLine(req: "r"))
        == object(#"{"type":"unpause","req":"r","session":"s1","lift_stop":true}"#))
    #expect(
      try object(HarnessRequest.restartAgent(session: "s1", liftStop: true).wireLine(req: "r"))
        == object(#"{"type":"restart-agent","req":"r","session":"s1","lift_stop":true}"#))
    #expect(
      try object(
        HarnessRequest.start(kind: "agent", location: "ms", liftStop: true).wireLine(req: "r"))
        == object(#"{"type":"start","req":"r","kind":"agent","location":"ms","lift_stop":true}"#))
    #expect(
      try object(HarnessRequest.start(kind: "agent", location: "ms").wireLine(req: "r"))
        == object(#"{"type":"start","req":"r","kind":"agent","location":"ms"}"#))
    #expect(
      try object(HarnessRequest.restartAgent(session: "s1").wireLine(req: "r"))
        == object(#"{"type":"restart-agent","req":"r","session":"s1"}"#))
    #expect(HarnessRequest.unpause(session: "s1", liftStop: true).session == "s1")
    #expect(HarnessRequest.restartAgent(session: "s1", liftStop: true).session == "s1")
  }

  @Test func unpauseAndDismissAreWrittenAsMahasReportShowsThem() throws {
    #expect(
      try object(HarnessRequest.unpause(session: "s1").wireLine(req: "r"))
        == object(#"{"type":"unpause","req":"r","session":"s1"}"#))
    #expect(
      try object(HarnessRequest.dismiss(session: "s1", ask: "1794481363814").wireLine(req: "r"))
        == object(#"{"type":"dismiss","req":"r","session":"s1","ask":"1794481363814"}"#))
    #expect(HarnessRequest.unpause(session: "s1").session == "s1")
    #expect(HarnessRequest.dismiss(session: "s2", ask: "held").session == "s2")
    #expect(
      try object(HarnessRequest.dismiss(session: "s1", ask: "held").wireLine(req: "r"))
        == object(#"{"type":"dismiss","req":"r","session":"s1","ask":"held"}"#),
      "Macromail's ask is `held`")
  }

  @Test func pushRegisterCarriesItsFeaturesOnlyWhenThereAreSome() throws {
    #expect(
      try object(
        HarnessRequest.pushRegister(token: "ab12", environment: "sandbox").wireLine(req: "r"))
        == object(#"{"type":"push-register","req":"r","token":"ab12","environment":"sandbox"}"#),
      "an older client's line is unchanged")
    #expect(
      try object(
        HarnessRequest.pushRegister(
          token: "ab12", environment: "production", features: [HarnessPushFeature.endedAlert]
        ).wireLine(req: "r"))
        == object(
          #"{"type":"push-register","req":"r","token":"ab12","environment":"production","features":["ended-alert"]}"#
        ))
    #expect(HarnessPushFeature.endedAlert == "ended-alert")
  }

  // MARK: The answers

  @Test func theAnswersDecode() {
    let unpaused = HarnessMessage(line: #"{"type":"unpaused","req":"r","session":"s1"}"#)
    #expect(unpaused == .unpaused(req: "r", session: "s1"))
    #expect(unpaused?.req == "r")
    #expect(unpaused?.session == "s1")
    let dismissed = HarnessMessage(
      line: #"{"type":"dismissed","req":"r","session":"s1","ask":"1794481363814"}"#)
    #expect(dismissed == .dismissed(req: "r", session: "s1", ask: "1794481363814"))
    #expect(dismissed?.req == "r")
    #expect(dismissed?.session == "s1")
  }

  @Test func anAnswerMissingAFieldIsNotDecoded() {
    #expect(
      HarnessMessage(line: #"{"type":"unpaused","req":"r"}"#) == .unknown(type: "unpaused"))
    #expect(
      HarnessMessage(line: #"{"type":"dismissed","req":"r","session":"s1"}"#)
        == .unknown(type: "dismissed"))
    #expect(
      HarnessMessage(line: #"{"type":"dismissed","req":"r","ask":"7"}"#)
        == .unknown(type: "dismissed"))
  }

  // MARK: The summary

  @Test func theSummaryCarriesCanUnpauseAndDismissed() {
    let paused = HarnessSessionSummary(object: [
      "state": "paused", "gate": "prompt", "can_unpause": true,
    ])
    #expect(paused.canUnpause)
    #expect(paused.dismissed == nil)
    let asked = HarnessSessionSummary(object: [
      "state": "approval", "gate": "approve", "dismissed": "1794481363814",
    ])
    #expect(asked.dismissed == "1794481363814")
    #expect(!asked.canUnpause)
    let older = HarnessSessionSummary(object: ["state": "paused"])
    #expect(!older.canUnpause, "absent: an older MICA, or not paused")
    #expect(older.dismissed == nil)
    #expect(
      !HarnessSessionSummary(object: ["can_unpause": "yes", "dismissed": 7]).canUnpause,
      "a field of the wrong type reads as absent")
    #expect(HarnessSessionSummary(object: ["dismissed": 7]).dismissed == nil)
    #expect(paused != older, "the fields take part in what a change is")
    #expect(asked != HarnessSessionSummary(object: ["state": "approval", "gate": "approve"]))
  }

  @Test func theFileAgentsSummaryCarriesThemToo() {
    let file = HarnessSessionSummary(object: [
      "agent": "awake",
      "agent_summary": ["state": "paused", "can_unpause": true],
    ])
    #expect(file.agentSummary?.canUnpause == true)
  }

  // MARK: The features

  @Test func theFeaturesOfferThem() {
    #expect(HarnessFeature.unpause == "unpause")
    #expect(HarnessFeature.dismiss == "dismiss")
    let both = client(hello: Self.helloWith, answer: "{}")
    #expect(both.canUnpause)
    #expect(both.canDismiss)
    let older = client(hello: Self.helloWithout, answer: "{}")
    #expect(!older.canUnpause)
    #expect(!older.canDismiss)
    #expect(!client(hello: nil, answer: "{}").canUnpause, "before the hello")
  }

  // MARK: The calls

  @Test func unpausingIsAnsweredOrRefused() async {
    let done = client(hello: Self.helloWith, answer: #"{"type":"unpaused","req":"REQ","session":"s1"}"#)
    #expect(failure(await done.unpause(session: "s1")) == nil)
    let tooOld =
      "this agent's MICA is too old to unpause; send it a message or restart it"
    let refused = client(
      hello: Self.helloWith,
      answer: #"{"type":"error","req":"REQ","session":"s1","message":"\#(tooOld)"}"#)
    #expect(
      failure(await refused.unpause(session: "s1")) == HarnessCallFailure(message: tooOld))
    let odd = client(hello: Self.helloWith, answer: #"{"type":"pausing","req":"REQ","session":"s1"}"#)
    #expect(
      failure(await odd.unpause(session: "s1"))
        == HarnessCallFailure(message: "unexpected answer to unpause"))
  }

  @Test func dismissingIsAnsweredOrRefused() async {
    let done = client(
      hello: Self.helloWith,
      answer: #"{"type":"dismissed","req":"REQ","session":"s1","ask":"7"}"#)
    #expect(failure(await done.dismiss(session: "s1", ask: "7")) == nil)
    let refused = client(
      hello: Self.helloWith,
      answer: #"{"type":"error","req":"REQ","session":"s1","message":"8 isn't the session's open ask"}"#)
    #expect(
      failure(await refused.dismiss(session: "s1", ask: "8"))
        == HarnessCallFailure(message: "8 isn't the session's open ask"))
  }

  @Test func neitherIsSentToAHubThatDoesNotOfferIt() async {
    let written = Written()
    let older = client(
      hello: Self.helloWithout, answer: #"{"type":"unpaused","req":"REQ","session":"s1"}"#,
      written: written)
    #expect(
      failure(await older.unpause(session: "s1"))
        == HarnessCallFailure(message: "the hub does not offer unpause"))
    #expect(
      failure(await older.dismiss(session: "s1", ask: "7"))
        == HarnessCallFailure(message: "the hub does not offer dismiss"))
    let before = client(
      hello: nil, answer: #"{"type":"unpaused","req":"REQ","session":"s1"}"#, written: written)
    #expect(failure(await before.unpause(session: "s1")) != nil, "before the hello")
    #expect(written.count == 0, "nothing was sent")
  }

  @Test func pushRegisterPassesItsFeaturesOn() async {
    let c = client(hello: Self.helloWith, answer: #"{"type":"push-registered","req":"REQ"}"#)
    #expect(
      failure(
        await c.pushRegister(
          token: "ab12", environment: "sandbox", features: [HarnessPushFeature.endedAlert]))
        == nil)
  }
}
