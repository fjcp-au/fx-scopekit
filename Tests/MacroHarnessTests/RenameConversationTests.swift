import Foundation
import MacroHarness
import Testing

/// `rename-conversation` (fx-agents-arch's `docs/plans/2026-11-22-rename-agent-design.md`,
/// "maha" and "scki"): the request, its answer, and the feature that offers it.
struct RenameConversationTests {
  private func object(_ line: String) throws -> NSDictionary {
    try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? NSDictionary)
  }

  private static let helloWith =
    #"{"type":"hello","protocol":1,"version":"1.125.0","kinds":["agent"],"root":"/r","client":1,"features":["restart-agent","rename-conversation"]}"#
  private static let helloWithout =
    #"{"type":"hello","protocol":1,"version":"1.124.0","kinds":["agent"],"root":"/r","client":1,"features":["restart-agent"]}"#

  /// A client whose transport answers each request with `text` (`REQ` standing for its `req`),
  /// after `hello`; `written` collects the lines the transport got.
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

  final class Written: @unchecked Sendable { var count = 0 }

  // MARK: The request

  @Test func theRequestIsWrittenAsTheDesignShowsIt() throws {
    let rename = HarnessRequest.renameConversation(
      conversation: "2026-11-22-125933+0800", location: "ms", name: "audit work")
    #expect(
      try object(rename.wireLine(req: "r1"))
        == object(
          #"{"type":"rename-conversation","req":"r1","location":"ms","conversation":"2026-11-22-125933+0800","name":"audit work"}"#
        ))
    #expect(rename.session == nil, "about a conversation, not a session")
    // A directory name is as good as a stamp, and the name is sent as typed.
    #expect(
      try object(
        HarnessRequest.renameConversation(
          conversation: "2026-11-22-125933+0800-old", location: "ms", name: "Zoë's \"plan\"")
          .wireLine(req: "r2"))
        == object(
          #"{"type":"rename-conversation","req":"r2","location":"ms","conversation":"2026-11-22-125933+0800-old","name":"Zoë's \"plan\""}"#
        ))
  }

  // MARK: The answer

  @Test func aFinishedRenameDecodes() {
    let reply = HarnessMessage(
      line:
        #"{"type":"conversation-renamed","req":"r1","location":"ms","conversation":"2026-11-22-125933+0800-old","renamed":"2026-11-22-125933+0800-audit-work","stamp":"2026-11-22-125933+0800"}"#
    )
    #expect(
      reply
        == .conversationRenamed(
          req: "r1", location: "ms", conversation: "2026-11-22-125933+0800-old",
          renamed: "2026-11-22-125933+0800-audit-work", stamp: "2026-11-22-125933+0800",
          pending: false), "`pending` is left out when false")
    #expect(reply?.req == "r1")
    #expect(reply?.session == nil)
  }

  @Test func aPendingRenameHasNoNewNameYet() {
    let reply = HarnessMessage(
      line:
        #"{"type":"conversation-renamed","req":"r1","location":"ms","conversation":"2026-11-22-125933+0800-old","renamed":"","stamp":"2026-11-22-125933+0800","pending":true}"#
    )
    #expect(
      reply
        == .conversationRenamed(
          req: "r1", location: "ms", conversation: "2026-11-22-125933+0800-old", renamed: "",
          stamp: "2026-11-22-125933+0800", pending: true))
    // An explicit false reads the same as none.
    #expect(
      HarnessMessage(
        line:
          #"{"type":"conversation-renamed","req":"r","location":"ms","conversation":"c","renamed":"d","stamp":"s","pending":false}"#
      ) == .conversationRenamed(
        req: "r", location: "ms", conversation: "c", renamed: "d", stamp: "s", pending: false))
  }

  @Test func aReplyMissingAFieldIsNotDecoded() {
    for line in [
      #"{"type":"conversation-renamed","req":"r","conversation":"c","renamed":"d","stamp":"s"}"#,
      #"{"type":"conversation-renamed","req":"r","location":"ms","renamed":"d","stamp":"s"}"#,
      #"{"type":"conversation-renamed","req":"r","location":"ms","conversation":"c","stamp":"s"}"#,
      #"{"type":"conversation-renamed","req":"r","location":"ms","conversation":"c","renamed":"d"}"#,
    ] {
      #expect(HarnessMessage(line: line) == .unknown(type: "conversation-renamed"))
    }
  }

  // MARK: The feature

  @Test func theFeatureOffersRenaming() {
    #expect(HarnessFeature.renameConversation == "rename-conversation")
    #expect(client(hello: Self.helloWith, answer: "{}").canRenameAgents)
    #expect(!client(hello: Self.helloWithout, answer: "{}").canRenameAgents, "an older maha")
    #expect(!client(hello: nil, answer: "{}").canRenameAgents, "before the hello")
  }

  // MARK: The call

  @Test func renamingReturnsWhatTheHarnessDidOrItsRefusal() async {
    let done = client(
      hello: Self.helloWith,
      answer:
        #"{"type":"conversation-renamed","req":"REQ","location":"ms","conversation":"2026-11-22-125933+0800-old","renamed":"2026-11-22-125933+0800-new","stamp":"2026-11-22-125933+0800"}"#
    )
    #expect(
      await done.renameConversation(
        conversation: "2026-11-22-125933+0800", location: "ms", name: "new")
        == .success(
          HarnessConversationRename(
            location: "ms", conversation: "2026-11-22-125933+0800-old",
            renamed: "2026-11-22-125933+0800-new", stamp: "2026-11-22-125933+0800")))
    let pending = client(
      hello: Self.helloWith,
      answer:
        #"{"type":"conversation-renamed","req":"REQ","location":"ms","conversation":"c-old","renamed":"","stamp":"c","pending":true}"#
    )
    #expect(
      await pending.renameConversation(conversation: "c", location: "ms", name: "new")
        == .success(
          HarnessConversationRename(
            location: "ms", conversation: "c-old", renamed: "", stamp: "c", pending: true)))
    let refused = client(
      hello: Self.helloWith,
      answer: #"{"type":"error","req":"REQ","message":"another conversation already has that name"}"#
    )
    #expect(
      await refused.renameConversation(conversation: "c", location: "ms", name: "dup")
        == .failure(HarnessCallFailure(message: "another conversation already has that name")))
  }

  @Test func aRefusalKeepsItsReason() async {
    let refused = client(
      hello: Self.helloWith,
      answer:
        #"{"type":"error","req":"REQ","message":"conversation not renamed (locked)","reason":"locked"}"#
    )
    #expect(
      await refused.renameConversation(conversation: "c", location: "ms", name: "n")
        == .failure(
          HarnessCallFailure(message: "conversation not renamed (locked)", reason: "locked")))
  }

  @Test func nothingIsSentToAnOlderHub() async {
    for hello in [Self.helloWithout, nil] {
      let written = Written()
      let client = client(
        hello: hello,
        answer:
          #"{"type":"conversation-renamed","req":"REQ","location":"ms","conversation":"c-old","renamed":"c-new","stamp":"c"}"#,
        written: written)
      #expect(
        await client.renameConversation(conversation: "c", location: "ms", name: "new")
          == .failure(HarnessCallFailure(message: "the hub does not offer rename-conversation")))
      #expect(written.count == 0)
    }
  }

  @Test func anAnswerOfAnotherTypeIsAFailureNotACrash() async {
    let odd = client(
      hello: Self.helloWith,
      answer: #"{"type":"nominated","req":"REQ","location":"ms","conversation":"c"}"#)
    #expect(
      await odd.renameConversation(conversation: "c", location: "ms", name: "n")
        == .failure(HarnessCallFailure(message: "unexpected answer to rename-conversation")))
  }
}
