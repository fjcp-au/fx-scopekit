import Foundation
import MacroHarness
import MacsSharedCore
import Testing

/// `conversations`, `nominate` and the typed calls: the protocol doc's own lines.
struct ConversationsTests {
  private func object(_ line: String) throws -> NSDictionary {
    try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? NSDictionary)
  }

  /// The doc's example (protocol.md, "Listing conversations"), one line on the wire.
  private static let docList =
    #"{"type":"conversations","req":"c1","items":["#
    + #"{"location":"ms","id":"2026-11-05-100000+1100-tabs","stamp":"2026-11-05-100000+1100","short":"tabs","slug":"tabs","last_active":1793833200,"active_elsewhere":false,"session":"s1"},"#
    + #"{"location":"ms","id":"2026-11-03-100000+1100-held","stamp":"2026-11-03-100000+1100","short":"held","slug":"held","last_active":1793660400,"active_elsewhere":true},"#
    + #"{"location":"ms","id":"2026-11-01-100000+1100","stamp":"2026-11-01-100000+1100","short":"100000","last_active":1793487600,"active_elsewhere":false}"#
    + #"]}"#

  @Test func theRequestsAreWrittenAsTheDocsShowThem() throws {
    #expect(
      try object(HarnessRequest.conversations().wireLine(req: "c1"))
        == object(#"{"type":"conversations","req":"c1"}"#))
    #expect(
      try object(HarnessRequest.conversations(location: "ms").wireLine(req: "c1"))
        == object(#"{"type":"conversations","req":"c1","location":"ms"}"#))
    #expect(
      try object(
        HarnessRequest.nominate(conversation: "2026-11-05-100000+1100-tabs", location: "ms")
          .wireLine(req: "r13"))
        == object(
          #"{"type":"nominate","req":"r13","location":"ms","conversation":"2026-11-05-100000+1100-tabs"}"#
        ))
    #expect(HarnessRequest.conversations().session == nil)
    #expect(HarnessRequest.nominate(conversation: "c", location: "ms").session == nil)
  }

  @Test func theDocsListDecodes() {
    let reply = HarnessMessage(line: Self.docList)
    #expect(reply?.req == "c1")
    #expect(reply?.session == nil)
    guard case .conversations(_, let items)? = reply else {
      Issue.record("not a conversations reply: \(String(describing: reply))")
      return
    }
    #expect(
      items == [
        HarnessConversation(
          location: "ms", id: "2026-11-05-100000+1100-tabs", stamp: "2026-11-05-100000+1100",
          short: "tabs", slug: "tabs", lastActive: Date(timeIntervalSince1970: 1_793_833_200),
          activeElsewhere: false, session: "s1"),
        HarnessConversation(
          location: "ms", id: "2026-11-03-100000+1100-held", stamp: "2026-11-03-100000+1100",
          short: "held", slug: "held", lastActive: Date(timeIntervalSince1970: 1_793_660_400),
          activeElsewhere: true),
        HarnessConversation(
          location: "ms", id: "2026-11-01-100000+1100", stamp: "2026-11-01-100000+1100",
          short: "100000", lastActive: Date(timeIntervalSince1970: 1_793_487_600)),
      ])
    #expect(items[2].slug == nil && items[2].session == nil && items[2].about == nil)
  }

  @Test func anItemWithMissingFieldsIsSkippedAndAnUnknownFieldIsIgnored() {
    let line =
      #"{"type":"conversations","req":"c","items":["#
      + #"{"location":"ms","id":"2026-11-01-100000+1100","stamp":"s","short":"s","active_elsewhere":false,"future":{"x":1}},"#
      + #"{"location":"ms"},{"id":"no-location"},{"location":"ms","id":"e","stamp":"e","short":"e","active_elsewhere":false,"slug":""}]}"#
    guard case .conversations(_, let items)? = HarnessMessage(line: line) else {
      Issue.record("not a conversations reply")
      return
    }
    // An item without its always-sent fields (location, id, stamp, short, active_elsewhere) is
    // skipped; an empty slug is none.
    #expect(items.count == 2)
    #expect(items[0].stamp == "s")
    #expect(items[0].lastActive == nil && !items[0].activeElsewhere)
    #expect(items[1].id == "e" && items[1].slug == nil)
  }

  @Test func aListWithNoItemsKeyIsNoList() {
    #expect(
      HarnessMessage(line: #"{"type":"conversations","req":"c"}"#)
        == .unknown(type: "conversations"))
    #expect(
      HarnessMessage(line: #"{"type":"conversations","req":"c","items":[]}"#)
        == .conversations(req: "c", items: []))
  }

  @Test func aFileConversationsAboutDecodes() {
    let line =
      #"{"type":"conversations","req":"c","items":["#
      + #"{"location":"ms","id":"a","stamp":"a","short":"a","active_elsewhere":false,"about":{"kind":"file","path":"docs/notes.md","file_id":{"device":16777232,"inode":4242},"orphaned":true}},"#
      + #"{"location":"ms","id":"b","stamp":"b","short":"b","active_elsewhere":false,"about":{"kind":"file","path":"docs/b.md"}},"#
      + #"{"location":"ms","id":"c","stamp":"c","short":"c","active_elsewhere":false,"about":{"kind":"web"}},"#
      + #"{"location":"ms","id":"d","stamp":"d","short":"d","active_elsewhere":false,"about":5}]}"#
    guard case .conversations(_, let items)? = HarnessMessage(line: line) else {
      Issue.record("not a conversations reply")
      return
    }
    #expect(items[0].about == .init(kind: "file", path: "docs/notes.md", orphaned: true))
    #expect(items[1].about == .init(kind: "file", path: "docs/b.md", orphaned: false))
    #expect(items[2].about == .init(kind: "web"))
    #expect(items[3].about == nil, "an about that isn't an object is none")
    #expect(items[0].isAbout(file: "docs/notes.md"))
    #expect(!items[0].isAbout(file: "docs/other.md"))
    #expect(!items[2].isAbout(file: "docs/notes.md"))
  }

  /// The package fields of an inactive row (protocol.md, "Listing conversations"; maha 1.149.1).
  private func packageItems() throws -> [HarnessConversation] {
    let line =
      #"{"type":"conversations","req":"c","items":["#
      + #"{"location":"ms","id":"engineer.agent","stamp":"s1","short":"engineer","slug":"engineer","active_elsewhere":false,"package":"engineer.agent"},"#
      + #"{"location":"ms","id":"docs/notes.md.agent","stamp":"s2","short":"notes","slug":"notes","active_elsewhere":false,"package":"docs/notes.md.agent","lost":true,"about":{"kind":"file","path":"docs/notes.md","orphaned":true}},"#
      + #"{"location":"ms","id":"copies/engineer.agent","stamp":"s1","short":"engineer","active_elsewhere":false,"package":"copies/engineer.agent","copy":true},"#
      + #"{"location":"ms","id":"old/engineer.agent","stamp":"s3","short":"090000","active_elsewhere":false,"package":"old/engineer.agent","clash":true},"#
      + #"{"location":"ms","id":"2026-11-01-100000+1100","stamp":"s4","short":"100000","active_elsewhere":false}]}"#
    guard case .conversations(_, let items)? = HarnessMessage(line: line) else {
      Issue.record("not a conversations reply")
      return []
    }
    return items
  }

  @Test func aPackageDecodes() throws {
    let items = try packageItems()
    #expect(items.count == 5)
    #expect(items[0].package == "engineer.agent")
    #expect(items[1].package == "docs/notes.md.agent")
    #expect(items[3].package == "old/engineer.agent")
  }

  @Test func lostDecodesAndAgreesWithOrphaned() throws {
    let items = try packageItems()
    #expect(items[1].lost)
    #expect(items[1].about?.orphaned == true)
    #expect(items[1].packageNotice == .lost)
    #expect(!items[0].lost && !items[2].lost && !items[3].lost)
  }

  @Test func copyDecodes() throws {
    let items = try packageItems()
    #expect(items[2].copy)
    #expect(items[2].session == nil && !items[2].activeElsewhere)
    #expect(items[2].packageNotice == .copy)
    #expect(!items[0].copy && !items[1].copy && !items[3].copy)
  }

  @Test func clashDecodes() throws {
    let items = try packageItems()
    #expect(items[3].clash)
    #expect(items[3].slug == nil, "the loser lists with no slug")
    #expect(items[3].packageNotice == .clash)
    #expect(!items[0].clash && !items[1].clash && !items[2].clash)
  }

  @Test func aPackageRowIsAtItsPackagesPlace() throws {
    let items = try packageItems()
    #expect(items[0].row == nil, "a package at the root")
    #expect(items[1].row == "docs")
    #expect(items[2].row == "copies")
    #expect(items[3].row == "old")
  }

  @Test func aStampFindsTheOriginalNotItsCopy() throws {
    let items = try packageItems()
    #expect(items[0].stamp == "s1" && items[2].stamp == "s1")
    #expect(HarnessConversation.original(withStamp: "s1", in: items)?.id == "engineer.agent")
    #expect(
      HarnessConversation.original(withStamp: "s1", in: items.reversed())?.id == "engineer.agent")
    #expect(HarnessConversation.original(withStamp: "s1", in: [items[2]]) == nil)
    #expect(HarnessConversation.original(withStamp: "none", in: items) == nil)
  }

  @Test func anOldHarnessSendsNoPackageFields() throws {
    let items = try packageItems()
    let old = items[4]
    #expect(old.package == nil)
    #expect(!old.lost && !old.copy && !old.clash)
    #expect(old.packageNotice == nil)
    #expect(old.row == nil)
    guard case .conversations(_, let docItems)? = HarnessMessage(line: Self.docList) else {
      Issue.record("not a conversations reply")
      return
    }
    #expect(docItems.count == 3)
    #expect(docItems.allSatisfy { $0.package == nil && $0.packageNotice == nil })
  }

  @Test func aMistypedOrEmptyPackageFieldIsAbsent() {
    let line =
      #"{"type":"conversations","req":"c","items":["#
      + #"{"location":"ms","id":"a","stamp":"a","short":"a","active_elsewhere":false,"package":"","lost":"yes","copy":1,"clash":null},"#
      + #"{"location":"ms","id":"b","stamp":"b","short":"b","active_elsewhere":false,"package":7}]}"#
    guard case .conversations(_, let items)? = HarnessMessage(line: line) else {
      Issue.record("not a conversations reply")
      return
    }
    #expect(items.count == 2)
    #expect(items.allSatisfy { $0.package == nil && $0.packageNotice == nil })
  }

  @Test func nominatedDecodes() {
    let reply = HarnessMessage(
      line:
        #"{"type":"nominated","req":"r13","location":"ms","conversation":"2026-11-05-100000+1100-tabs"}"#
    )
    #expect(
      reply
        == .nominated(req: "r13", location: "ms", conversation: "2026-11-05-100000+1100-tabs"))
    #expect(reply?.req == "r13")
    #expect(HarnessMessage(line: #"{"type":"nominated","req":"r","location":"ms"}"#) == .unknown(type: "nominated"))
  }

  // MARK: The typed calls

  /// Answers each request the client writes with `reply`, adding its `req`.
  private func answering(_ reply: String) -> (HarnessClient, ClientTests.Recorder) {
    let recorder = ClientTests.Recorder()
    let box = ClientTests.Box<HarnessClient?>(nil)
    let client = HarnessClient(
      write: { line in
        recorder.write(line)
        let req = (try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])?["req"]
        if let req = req as? String {
          let answer = reply.replacingOccurrences(of: "REQ", with: req)
          box.value?.receive(line: answer)
        }
      },
      deliver: recorder.deliver)
    box.value = client
    return (client, recorder)
  }

  @Test func conversationsListsThemOrSaysWhyNot() async throws {
    let (client, recorder) = answering(Self.docList.replacingOccurrences(of: #""c1""#, with: #""REQ""#))
    guard case .success(let items) = await client.conversations(location: "ms") else {
      Issue.record("not a success")
      return
    }
    #expect(items.map(\.id).first == "2026-11-05-100000+1100-tabs" && items.count == 3)
    #expect(try object(recorder.written[0])["location"] as? String == "ms")

    let (refused, _) = answering(
      #"{"type":"error","req":"REQ","message":"nope isn't a microspace"}"#)
    #expect(
      await refused.conversations(location: "nope")
        == .failure(HarnessCallFailure(message: "nope isn't a microspace")))

    let (odd, _) = answering(#"{"type":"pong","req":"REQ"}"#)
    #expect(
      await odd.conversations()
        == .failure(HarnessCallFailure(message: "unexpected answer to conversations")))
  }

  @Test func nominateReturnsTheFullIdOrTheRefusal() async {
    let (client, _) = answering(
      #"{"type":"nominated","req":"REQ","location":"ms","conversation":"2026-11-05-100000+1100-tabs"}"#
    )
    #expect(
      await client.nominate(conversation: "2026-11-05-100000+1100", location: "ms")
        == .success("2026-11-05-100000+1100-tabs"))
    let (refused, _) = answering(#"{"type":"error","req":"REQ","message":"no mail without a macrospace"}"#)
    #expect(
      await refused.nominate(conversation: "x", location: "ms")
        == .failure(HarnessCallFailure(message: "no mail without a macrospace")))
  }

  @Test func deleteConversationReturnsWhatWasRemovedOrTheRefusal() async {
    let (client, recorder) = answering(
      #"{"type":"conversation-removed","req":"REQ","location":"ms","conversation":"2026-11-05-100000+1100-tabs","mail_recipient_cleared":true}"#
    )
    #expect(
      await client.deleteConversation(conversation: "100000+1100-ta", location: "ms")
        == .success(
          HarnessConversationRemoval(
            location: "ms", conversation: "2026-11-05-100000+1100-tabs",
            mailRecipientCleared: true)))
    #expect(recorder.written[0].contains(#""type":"delete-conversation""#))
    let (binned, _) = answering(
      #"{"type":"conversation-removed","req":"REQ","location":"ms","conversation":"c","bin":"/Users/me/.Trash/c","mail_recipient_cleared":false}"#
    )
    #expect(
      await binned.deleteConversation(conversation: "c", location: "ms")
        == .success(
          HarnessConversationRemoval(location: "ms", conversation: "c", bin: "/Users/me/.Trash/c")),
      "the Bin's place reaches the caller")
    let (refused, _) = answering(
      #"{"type":"error","req":"REQ","message":"conversation not deleted (locked): device busy"}"#)
    #expect(
      await refused.deleteConversation(conversation: "c", location: "ms")
        == .failure(
          HarnessCallFailure(message: "conversation not deleted (locked): device busy")))
  }
}
