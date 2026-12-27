import Foundation
import MacroHarness
import Testing

/// `restart-agent` and `stop-agent` (hub 1.103.0, "Restart and stop an agent mid-turn"): the
/// lines are the hub's own, as `macroharness-wire`'s `wire.rs` and `docs/protocol.md` give them.
struct AgentEndingTests {
  private func object(_ line: String) throws -> NSDictionary {
    try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? NSDictionary)
  }

  // MARK: The wire

  @Test func theRequestsAreWrittenAsTheHubReadsThem() throws {
    #expect(
      try object(HarnessRequest.restartAgent(session: "s5").wireLine(req: "r28"))
        == object(#"{"type":"restart-agent","req":"r28","session":"s5"}"#))
    #expect(
      try object(HarnessRequest.stopAgent(session: "s5").wireLine(req: "r29"))
        == object(#"{"type":"stop-agent","req":"r29","session":"s5"}"#))
    #expect(HarnessRequest.restartAgent(session: "s5").session == "s5")
    #expect(HarnessRequest.stopAgent(session: "s5").session == "s5")
  }

  @Test func theRepliesDecode() {
    let restarting = HarnessMessage(
      line: #"{"type":"agent-restarting","req":"r28","session":"s5","was":"awake"}"#)
    #expect(restarting == .agentRestarting(req: "r28", session: "s5", was: .awake))
    #expect(restarting?.req == "r28")
    #expect(restarting?.session == "s5")
    let stopping = HarnessMessage(
      line: #"{"type":"agent-stopping","req":"r29","session":"s5","was":"asleep"}"#)
    #expect(stopping == .agentStopping(req: "r29", session: "s5", was: .asleep))
    #expect(stopping?.req == "r29")
    #expect(stopping?.session == "s5")
  }

  @Test func aReplyWithoutAFieldItAlwaysHasIsUnknown() {
    #expect(
      HarnessMessage(line: #"{"type":"agent-restarting","req":"r","session":"s5"}"#)
        == .unknown(type: "agent-restarting"))
    #expect(
      HarnessMessage(line: #"{"type":"agent-stopping","req":"r","was":"awake"}"#)
        == .unknown(type: "agent-stopping"))
    #expect(
      HarnessMessage(line: #"{"type":"agent-stopping","req":"r","session":"s5","was":"dozing"}"#)
        == .unknown(type: "agent-stopping"))
  }

  @Test func aRefusalIsAnError() {
    let line =
      #"{"type":"error","req":"r28","session":"s5","message":"the file has no conversation to restart"}"#
    #expect(
      HarnessMessage(line: line)
        == .error(
          req: "r28", session: "s5", message: "the file has no conversation to restart"))
  }

  // MARK: The summary

  @Test func aSummaryCarriesAgentEndingWhileOneIsUnderWay() {
    let restarting = HarnessSessionSummary(object: [
      "path": "notes.md", "state": "idle", "agent": "awake", "agent_ending": "restarting",
    ])
    #expect(restarting.agentEnding == "restarting")
    #expect(restarting.isAgentRestarting)
    #expect(!restarting.isAgentStopping)
    #expect(restarting.isAgentAwake)
    let stopped = HarnessSessionSummary(object: [
      "path": "notes.md", "agent": "asleep", "agent_ending": "stopped",
    ])
    #expect(stopped.agentEnding == "stopped")
    #expect(stopped.isAgentStopping)
    #expect(!stopped.isAgentRestarting)
    let plain = HarnessSessionSummary(object: ["path": "notes.md", "agent": "awake"])
    #expect(plain.agentEnding == nil)
    #expect(!plain.isAgentRestarting && !plain.isAgentStopping)
    #expect(plain != restarting)
  }

  @Test func theSummaryInASessionLineCarriesIt() throws {
    let line =
      #"{"type":"session-updated","session":"s5","summary":{"path":"a.md","state":"working","agent":"awake","agent_ending":"restarting"}}"#
    guard case .sessionUpdated(_, let summary)? = HarnessMessage(line: line) else {
      Issue.record("not a session-updated")
      return
    }
    #expect(summary.agentEnding == "restarting")
  }

  // MARK: The hello's features

  private static let helloWith =
    #"{"type":"hello","protocol":1,"version":"1.103.0","kinds":["agent","viewer"],"root":"/r","client":1,"features":["restart-agent","stop-agent"]}"#
  private static let helloWithout =
    #"{"type":"hello","protocol":1,"version":"1.102.0","kinds":["agent","viewer"],"root":"/r","client":1}"#

  @Test func featuresAreReadFromTheHello() {
    #expect(
      HarnessHelloInfo(line: Self.helloWith)?.features == ["restart-agent", "stop-agent"])
    #expect(HarnessHelloInfo(line: Self.helloWithout)?.features == [])
    #expect(HarnessHelloInfo(line: Self.helloWithout) == HarnessHelloInfo())
  }

  /// A client whose transport answers each request with `text` (`REQ` standing for its
  /// `req`), after `hello`; `sent` collects what the transport got.
  private func client(
    hello: String?, answer text: String, sent: Sent = Sent()
  ) -> HarnessClient {
    let transport = DecideTests.Answering { req in
      sent.count += 1
      return HarnessMessage(line: text.replacingOccurrences(of: "REQ", with: req)).map {
        .reply($0)
      } ?? .failed("unreadable")
    }
    let client = HarnessClient(transport: transport, deliver: { _ in })
    if let hello { client.receive(line: hello) }
    return client
  }

  final class Sent: @unchecked Sendable { var count = 0 }

  // MARK: The calls

  @Test func theCallsAreOfferedByKindAndByFeature() {
    let both = client(hello: Self.helloWith, answer: "{}")
    #expect(both.offers(feature: HarnessFeature.restartAgent))
    #expect(both.canRestartAgent(ofKind: HarnessKind.viewer))
    #expect(both.canRestartAgent(ofKind: HarnessKind.editor))
    #expect(both.canStopAgent(ofKind: HarnessKind.viewer))
    #expect(!both.canRestartAgent(ofKind: HarnessKind.agent), "the folder feature isn't listed")
    #expect(!both.canStopAgent(ofKind: HarnessKind.agent))
    #expect(!both.canRestartAgent(ofKind: HarnessKind.terminal), "a terminal has no agent")
    let folder = client(
      hello:
        #"{"type":"hello","protocol":1,"version":"1.103.0","kinds":["agent"],"root":"/r","client":1,"features":["restart-folder-agent","stop-folder-agent"]}"#,
      answer: "{}")
    #expect(folder.canRestartAgent(ofKind: HarnessKind.agent))
    #expect(folder.canStopAgent(ofKind: HarnessKind.agent))
    #expect(!folder.canRestartAgent(ofKind: HarnessKind.viewer))
  }

  @Test func theCallsAreNotOfferedWithoutTheFeature() async {
    for hello in [Self.helloWithout, nil] {
      let sent = Sent()
      let client = client(
        hello: hello, answer: #"{"type":"agent-restarting","req":"REQ","session":"s5","was":"awake"}"#,
        sent: sent)
      #expect(!client.canRestartAgent(ofKind: HarnessKind.viewer))
      #expect(!client.canStopAgent(ofKind: HarnessKind.viewer))
      let restart = await client.restartAgent(session: "s5", kind: HarnessKind.viewer)
      let stop = await client.stopAgent(session: "s5", kind: HarnessKind.viewer)
      #expect(
        restart == .failure(HarnessCallFailure(message: "the hub does not offer restart-agent")))
      #expect(stop == .failure(HarnessCallFailure(message: "the hub does not offer stop-agent")))
      #expect(sent.count == 0, "nothing reaches an older hub")
    }
  }

  @Test func aRestartAndAStopAnswerWithWhatTheAgentWas() async {
    let restart = await client(
      hello: Self.helloWith,
      answer: #"{"type":"agent-restarting","req":"REQ","session":"s5","was":"awake"}"#
    ).restartAgent(session: "s5", kind: HarnessKind.viewer)
    #expect(restart == .success(.awake))
    let stop = await client(
      hello: Self.helloWith,
      answer: #"{"type":"agent-stopping","req":"REQ","session":"s5","was":"asleep"}"#
    ).stopAgent(session: "s5", kind: HarnessKind.editor)
    #expect(stop == .success(.asleep))
  }

  @Test func theHubsRefusalIsTheFailure() async {
    let refused = await client(
      hello: Self.helloWith,
      answer:
        #"{"type":"error","req":"REQ","session":"s5","message":"the file has no conversation to restart"}"#
    ).restartAgent(session: "s5", kind: HarnessKind.viewer)
    #expect(
      refused
        == .failure(HarnessCallFailure(message: "the file has no conversation to restart")))
    let wrong = await client(
      hello: Self.helloWith, answer: #"{"type":"pong","req":"REQ"}"#
    ).stopAgent(session: "s5", kind: HarnessKind.viewer)
    #expect(wrong == .failure(HarnessCallFailure(message: "unexpected answer to stop-agent")))
  }
}
