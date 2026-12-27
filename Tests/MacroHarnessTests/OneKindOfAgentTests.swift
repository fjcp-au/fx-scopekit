import Foundation
import MacroHarness
import MacsSharedCore
import Testing

/// One kind of agent (design 084222, "One kind of agent"; fx-microprotocol 8.7.0,
/// `docs/agent-packages.md`): the `about` on a summary and on a listing, and the
/// `attach-agent` and `detach-agent` requests with their answers and refusals, as in
/// mitp's fixture `agent-packages.jsonl`.
struct OneKindOfAgentTests {
  private func object(_ line: String) throws -> NSDictionary {
    try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? NSDictionary)
  }

  private static let hello =
    #"{"type":"hello","protocol":1,"version":"1.180.0","kinds":["agent"],"root":"/r","client":1,"features":["agent-packages","attach-agent"]}"#
  private static let helloWithout =
    #"{"type":"hello","protocol":1,"version":"1.170.0","kinds":["agent"],"root":"/r","client":1,"features":["agent-packages"]}"#

  private func client(hello: String? = hello, answer text: String) -> HarnessClient {
    let transport = DecideTests.Answering { req in
      HarnessMessage(line: text.replacingOccurrences(of: "REQ", with: req)).map { .reply($0) }
        ?? .failed("unreadable")
    }
    let client = HarnessClient(transport: transport, deliver: { _ in })
    if let hello { client.receive(line: hello) }
    return client
  }

  // MARK: The summary and the listing

  @Test func aSummaryCarriesWhatItIsAttachedTo() throws {
    let attached = HarnessSessionSummary(
      object: try object(
        #"{"state":"idle","package":"docs/notes.md.agent","about":"notes.md","cwd":"docs"}"#)
        as! [String: Any])
    #expect(attached.about == "notes.md")
    #expect(attached.attachedFilePath == "docs/notes.md")
    let atRoot = HarnessSessionSummary(package: "README.md.agent", about: "README.md")
    #expect(atRoot.attachedFilePath == "README.md")
  }

  @Test func aDetachedOrOlderSummaryHasNoFile() throws {
    for json in [
      #"{"state":"idle","package":"docs/engineer.agent"}"#,
      #"{"state":"idle","package":"docs/engineer.agent","about":""}"#,
      #"{"state":"idle","package":"docs/engineer.agent","about":{"kind":"file","path":"x"}}"#,
    ] {
      let summary = HarnessSessionSummary(object: try object(json) as! [String: Any])
      #expect(summary.about == nil, "\(json)")
      #expect(summary.attachedFilePath == nil)
    }
    #expect(HarnessSessionSummary(about: "notes.md").attachedFilePath == nil, "no package")
  }

  private func listedAbout(_ fields: String) -> HarnessConversation.About? {
    let line =
      #"{"type":"conversations","req":"r1","items":[{"location":"ms","id":"docs/notes.md.agent","stamp":"s1","short":"s1","active_elsewhere":false,\#(fields)}]}"#
    guard case .conversations(_, let items)? = HarnessMessage(line: line) else { return nil }
    return items.first?.about
  }

  @Test func aListingsAboutIsAFileNameOrTheOldObject() {
    #expect(
      listedAbout(#""package":"docs/notes.md.agent","about":"notes.md""#)
        == .init(kind: "file", path: "docs/notes.md", orphaned: false))
    #expect(
      listedAbout(#""package":"README.md.agent","about":"README.md""#)
        == .init(kind: "file", path: "README.md", orphaned: false))
    #expect(
      listedAbout(#""about":{"kind":"file","path":"a/b.md","orphaned":true}"#)
        == .init(kind: "file", path: "a/b.md", orphaned: true))
    #expect(listedAbout(#""package":"docs/x.agent""#) == nil)
    #expect(listedAbout(#""package":"docs/x.agent","about":"""#) == nil)
  }

  // MARK: The requests

  @Test func attachAndDetachAreWrittenAboutAMicrospace() throws {
    let attach = HarnessRequest.attachAgent(agent: "a1", location: "ms", path: "docs/notes.md")
    #expect(
      try object(attach.wireLine(req: "r1"))
        == object(
          #"{"type":"attach-agent","agent":"a1","location":"ms","path":"docs/notes.md","req":"r1"}"#
        ))
    #expect(attach.session == nil)
    let detach = HarnessRequest.detachAgent(agent: "a1", location: "ms")
    #expect(
      try object(detach.wireLine(req: "r2"))
        == object(#"{"type":"detach-agent","agent":"a1","location":"ms","req":"r2"}"#))
    #expect(detach.session == nil)
  }

  // MARK: The answers

  @Test func theAnswersCarryTheirFieldsOrNone() {
    let attached = HarnessMessage(
      line:
        #"{"type":"agent-attached","location":"ms","req":"r1","agent":"a1","path":"docs/notes.md","package":"docs/notes.md.agent"}"#
    )
    #expect(
      attached
        == .agentAttached(
          req: "r1", agent: "a1", path: "docs/notes.md", package: "docs/notes.md.agent"))
    #expect(attached?.req == "r1")
    #expect(attached?.session == nil)
    #expect(
      HarnessMessage(line: #"{"type":"agent-attached","req":"r1","agent":"a1"}"#)
        == .agentAttached(req: "r1", agent: "a1", path: nil, package: nil))
    let detached = HarnessMessage(
      line:
        #"{"type":"agent-detached","location":"ms","req":"r2","agent":"a1","package":"docs/Untitled.agent"}"#
    )
    #expect(detached == .agentDetached(req: "r2", agent: "a1", package: "docs/Untitled.agent"))
    #expect(detached?.session == nil)
  }

  @Test func theSessionAnswersAreStillTheirOwn() {
    #expect(
      HarnessMessage(
        line: #"{"type":"attached","req":"r1","session":"s1","kind":"agent","location":"ms"}"#)
        == .attached(req: "r1", session: "s1", kind: "agent", location: "ms"))
    #expect(
      HarnessMessage(line: #"{"type":"detached","req":"r1","session":"s1"}"#)
        == .detached(req: "r1", session: "s1"))
  }

  @Test func aRefusalWithAFileAgentKeepsItsStamp() {
    let line =
      #"{"type":"error","req":"r9","message":"taken","reason":"file-has-agent","file_agent":"2026-11-12-101500+1100"}"#
    #expect(
      HarnessMessage(line: line)
        == .attachRefused(
          req: "r9", message: "taken", reason: "file-has-agent",
          fileAgent: "2026-11-12-101500+1100"))
    #expect(HarnessMessage(line: line)?.session == nil)
    #expect(
      HarnessMessage(line: #"{"type":"error","req":"r9","message":"x","reason":"not-a-file"}"#)
        == .error(req: "r9", session: nil, message: "x", reason: "not-a-file"))
  }

  // MARK: The calls

  @Test func attachGivesThePackageWhenSaid() async {
    let named = await client(
      answer: #"{"type":"agent-attached","req":"REQ","agent":"a1","package":"docs/notes.md.agent"}"#
    ).attachAgent(agent: "a1", location: "ms", path: "docs/notes.md")
    #expect(named == .success("docs/notes.md.agent"))
    let unnamed = await client(answer: #"{"type":"agent-attached","req":"REQ","agent":"a1"}"#)
      .attachAgent(agent: "a1", location: "ms", path: "docs/notes.md")
    #expect(unnamed == .success(nil))
  }

  @Test func detachGivesTheNewPackageWhenSaid() async {
    let named = await client(
      answer: #"{"type":"agent-detached","req":"REQ","agent":"a1","package":"docs/Untitled.agent"}"#
    ).detachAgent(agent: "a1", location: "ms")
    #expect(named == .success("docs/Untitled.agent"))
    let unnamed = await client(answer: #"{"type":"agent-detached","req":"REQ","agent":"a1"}"#)
      .detachAgent(agent: "a1", location: "ms")
    #expect(unnamed == .success(nil))
  }

  @Test func aRefusalKeepsItsReason() async {
    let result = await client(
      answer: #"{"type":"error","req":"REQ","message":"busy","reason":"agent-busy"}"#
    ).attachAgent(agent: "a1", location: "ms", path: "x")
    #expect(result == .failure(HarnessCallFailure(message: "busy", reason: "agent-busy")))
  }

  @Test func aFileThatHasAnAgentNamesIt() async {
    let result = await client(
      answer:
        #"{"type":"error","req":"REQ","message":"taken","reason":"file-has-agent","file_agent":"s7"}"#
    ).attachAgent(agent: "a1", location: "ms", path: "x")
    #expect(
      result
        == .failure(
          HarnessCallFailure(message: "taken", reason: "file-has-agent", agent: "s7")))
  }

  @Test func neitherIsSentWithoutTheFeature() async {
    let plain = client(
      hello: Self.helloWithout, answer: #"{"type":"agent-attached","req":"REQ","agent":"a1"}"#)
    #expect(!plain.canAttach)
    guard case .failure = await plain.attachAgent(agent: "a1", location: "ms", path: "x") else {
      Issue.record("attach went out")
      return
    }
    guard case .failure = await plain.detachAgent(agent: "a1", location: "ms") else {
      Issue.record("detach went out")
      return
    }
    #expect(client(answer: "{}").canAttach)
  }
}
