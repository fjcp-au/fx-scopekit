import Foundation
import MacroHarness
import Testing

/// `archive-conversation` (fx-macroharness's `docs/protocol.md`, "Archiving an agent"; arch's
/// `docs/2026-12-02-archive-done-agents-design.md`): the request, its answer, the feature that
/// offers it, and the badge's rule for an automatic archive.
struct ArchiveConversationTests {
  private func object(_ line: String) throws -> NSDictionary {
    try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? NSDictionary)
  }

  private static let helloWith =
    #"{"type":"hello","protocol":1,"version":"1.130.0","kinds":["agent"],"root":"/r","client":1,"features":["rename-conversation","archive-conversation"]}"#
  private static let helloWithout =
    #"{"type":"hello","protocol":1,"version":"1.129.0","kinds":["agent"],"root":"/r","client":1,"features":["rename-conversation"]}"#

  private static let reply =
    #"{"type":"conversation-archived","req":"REQ","location":"ms","conversation":"2026-11-22-125933+0800-tabs","archived":"z_archive/tabs.agent","mail_recipient_cleared":true}"#

  /// A client whose transport answers each request with `text` (`REQ` standing for its `req`),
  /// after `hello`; `written` counts the requests sent.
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

  @Test func theRequestIsWrittenAsTheDocsShowIt() throws {
    let archive = HarnessRequest.archiveConversation(conversation: "tabs.agent", location: "ms")
    #expect(
      try object(archive.wireLine(req: "a1"))
        == object(
          #"{"type":"archive-conversation","req":"a1","location":"ms","conversation":"tabs.agent"}"#))
    #expect(archive.session == nil, "about a conversation, not a session")
  }

  @Test func theReplyDecodesAndGoesToTheRequesterAlone() {
    let line = Self.reply.replacingOccurrences(of: "REQ", with: "a1")
    let message = HarnessMessage(line: line)
    #expect(
      message
        == .conversationArchived(
          req: "a1", location: "ms", conversation: "2026-11-22-125933+0800-tabs",
          archived: "z_archive/tabs.agent", mailRecipientCleared: true))
    #expect(message?.req == "a1")
    #expect(message?.session == nil)
  }

  @Test func aReplyMissingAFieldIsNotDecoded() {
    let lines = [
      #"{"type":"conversation-archived","req":"a","conversation":"c","archived":"z_archive/c","mail_recipient_cleared":false}"#,
      #"{"type":"conversation-archived","req":"a","location":"ms","archived":"z_archive/c","mail_recipient_cleared":false}"#,
      #"{"type":"conversation-archived","req":"a","location":"ms","conversation":"c","mail_recipient_cleared":false}"#,
      #"{"type":"conversation-archived","req":"a","location":"ms","conversation":"c","archived":"z_archive/c"}"#,
      #"{"type":"conversation-archived","req":"a","location":"ms","conversation":"c","archived":"z_archive/c","mail_recipient_cleared":1}"#,
    ]
    for line in lines {
      #expect(HarnessMessage(line: line) == .unknown(type: "conversation-archived"))
    }
  }

  @Test func theFeatureOffersArchiving() {
    #expect(HarnessFeature.archiveConversation == "archive-conversation")
    #expect(client(hello: Self.helloWith, answer: "{}").canArchiveAgents)
    #expect(!client(hello: Self.helloWithout, answer: "{}").canArchiveAgents, "an older maha")
    #expect(!client(hello: nil, answer: "{}").canArchiveAgents, "before the hello")
  }

  @Test func archivingReturnsWhatTheHarnessDidOrItsRefusal() async {
    let done = client(hello: Self.helloWith, answer: Self.reply)
    #expect(
      await done.archiveConversation(conversation: "tabs.agent", location: "ms")
        == .success(
          HarnessConversationArchive(
            location: "ms", conversation: "2026-11-22-125933+0800-tabs",
            archived: "z_archive/tabs.agent", mailRecipientCleared: true)))
    let refused = client(
      hello: Self.helloWith,
      answer: #"{"type":"error","req":"REQ","message":"tabs is running here: stop it first"}"#)
    #expect(
      await refused.archiveConversation(conversation: "tabs", location: "ms")
        == .failure(HarnessCallFailure(message: "tabs is running here: stop it first")))
  }

  @Test func anOlderHubGetsNothingSent() async {
    let written = Written()
    let old = client(hello: Self.helloWithout, answer: Self.reply, written: written)
    #expect(
      await old.archiveConversation(conversation: "tabs", location: "ms")
        == .failure(HarnessCallFailure(message: "the hub does not offer archive-conversation")))
    #expect(written.count == 0)
  }

  @Test func anOddAnswerIsAFailure() async {
    let odd = client(hello: Self.helloWith, answer: #"{"type":"nominated","req":"REQ","location":"ms","conversation":"c"}"#)
    #expect(
      await odd.archiveConversation(conversation: "c", location: "ms")
        == .failure(HarnessCallFailure(message: "unexpected answer to archive-conversation")))
  }
}
