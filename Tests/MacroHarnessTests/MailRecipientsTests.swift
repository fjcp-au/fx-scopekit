import Foundation
@testable import MacroHarness
import MamaProtocol
import Testing

/// `QueuedEntries.lastAppendable` and `MailRecipients`, shared by the Mac and the phone.
@Suite struct QueuedEntriesTests {
  private func line(_ id: String, _ source: String, _ text: String) -> HarnessQueuedLine {
    HarnessQueuedLine(id: id, source: source, text: text)
  }

  @Test func theLastWatcherEntryIsTheOneToAppendTo() {
    let queue = [line("q1", "watcher", "first"), line("q2", "watcher", "second")]
    #expect(QueuedEntries.lastAppendable(queue)?.id == "q2")
  }

  @Test func mailsEntriesAreSkipped() {
    let queue = [line("q1", "watcher", "ask"), line("q2", "mail", "check your macromail")]
    #expect(QueuedEntries.lastAppendable(queue)?.id == "q1")
    #expect(QueuedEntries.lastAppendable([line("q2", "mail", "m")]) == nil)
  }

  @Test func aShellLineLastMeansNothingToAppendTo() {
    // The last watcher entry decides; appending to the plain one before it would put the
    // text ahead of the `$` line.
    let shellLast = [line("q1", "watcher", "ask"), line("q3", "watcher", "$ ls")]
    #expect(QueuedEntries.lastAppendable(shellLast) == nil)
    let mailAfter = shellLast + [line("q4", "mail", "check your macromail")]
    #expect(QueuedEntries.lastAppendable(mailAfter) == nil)
    #expect(QueuedEntries.lastAppendable([line("q1", "watcher", "$")]) == nil)
    let plainAfter = shellLast + [line("q5", "watcher", "and tabs")]
    #expect(QueuedEntries.lastAppendable(plainAfter)?.id == "q5")
    #expect(QueuedEntries.lastAppendable([line("q1", "watcher", "$5 please")])?.id == "q1")
  }

  @Test func anEmptyQueueHasNone() {
    #expect(QueuedEntries.lastAppendable([]) == nil)
    #expect(QueuedEntries.lastAppendable(HarnessSessionSummary(state: "idle", activity: "idle")) == nil)
  }

  @Test func aSummarysQueueIsRead() {
    let summary = HarnessSessionSummary(
      state: "working", activity: "working", queued: [line("q4", "watcher", "and tabs")])
    #expect(QueuedEntries.lastAppendable(summary)?.id == "q4")
  }
}

@Suite struct MailRecipientsTests {
  let root = "/Users/me/Development/fx-agents"
  let box = "/Users/me/Development/fx-agents/_common/fx-agents-arch"
  let comms = "2026-11-20-072555+1100"
  let manager = "2026-11-19-090000+1100"
  let old = "2026-11-10-080000+1100"

  private func conversation(
    _ stamp: String, _ slug: String, live: Bool, location: String = "_common/fx-agents-arch"
  ) -> HarnessConversation {
    HarnessConversation(
      location: location, id: "\(stamp)-\(slug)", stamp: stamp, short: slug, slug: slug,
      session: live ? "s-\(slug)" : nil)
  }

  private func microbox(
    recipient: String? = nil, to: [String?] = [], path: String? = nil
  ) -> Microbox {
    Microbox(
      path: path ?? box, address: "arch", inbox: to.count, recipient: recipient,
      inboxMessages: to.enumerated().map {
        InboxMessage(id: "m\($0.offset)", toConversation: $0.element)
      })
  }

  private var all: [HarnessConversation] {
    [
      conversation(comms, "comms", live: true), conversation(manager, "manager", live: true),
      conversation(old, "old", live: false),
      conversation(
        "2026-11-21-100000+1100", "elsewhere", live: true, location: "scopes/fx-scopekit"),
    ]
  }

  private func text(_ rows: [MailRecipientRow]) -> [String] {
    rows.map {
      "\($0.display.text)\($0.isReceiver ? " *" : "") \($0.unread)\($0.live ? "" : " idle")"
    }
  }

  @Test func everyLiveAgentOfTheMicrospaceIsARowWithTheReceiverFirst() {
    let rows = MailRecipients.rows(for: microbox(recipient: manager), conversations: all)
    #expect(text(rows) == ["arch/manager * 0", "arch/comms 0"])
  }

  @Test func eachMessageCountsForItsNamedConversation() {
    let rows = MailRecipients.rows(
      for: microbox(recipient: comms, to: [manager, manager, comms]), conversations: all)
    #expect(text(rows) == ["arch/comms * 1", "arch/manager 2"])
  }

  @Test func aMessageNamingNoConversationOrAnUnknownOneGoesToTheReceiver() {
    let rows = MailRecipients.rows(
      for: microbox(recipient: comms, to: [nil, "", "2099-01-01-000000+1100", manager]),
      conversations: all)
    #expect(text(rows) == ["arch/comms * 3", "arch/manager 1"])
  }

  @Test func aStampGivenAsAFullNameStillResolves() {
    let rows = MailRecipients.rows(
      for: microbox(recipient: "\(comms)-comms", to: ["\(manager)-manager"]), conversations: all)
    #expect(text(rows) == ["arch/comms * 0", "arch/manager 1"])
  }

  @Test func anInactiveConversationShowsOnlyWithMailAndIsGreyed() {
    let without = MailRecipients.rows(for: microbox(recipient: comms), conversations: all)
    #expect(!without.contains { $0.display.text == "arch/old" })
    let with = MailRecipients.rows(
      for: microbox(recipient: comms, to: [old]), conversations: all)
    #expect(text(with) == ["arch/comms * 0", "arch/manager 0", "arch/old 1 idle"])
    #expect(with.last?.live == false)
  }

  @Test func mailWithNoReceiverToGoToHasARecipientRow() {
    let rows = MailRecipients.rows(for: microbox(recipient: nil, to: [nil, nil]), conversations: all)
    #expect(text(rows) == ["arch/(recipient) * 2 idle", "arch/comms 0", "arch/manager 0"])
    #expect(rows[0].stamp == nil)
    let gone = MailRecipients.rows(
      for: microbox(recipient: "2099-01-01-000000+1100", to: [nil]), conversations: all)
    #expect(gone.first?.display.text == "arch/(recipient)")
  }

  @Test func otherMicrospacesConversationsAreNotRows() {
    let rows = MailRecipients.rows(for: microbox(recipient: comms), conversations: all)
    #expect(!rows.contains { $0.display.text == "arch/elsewhere" })
    let other = MailRecipients.rows(
      for: microbox(path: root + "/scopes/fx-scopekit"), conversations: all)
    #expect(text(other) == ["arch/elsewhere 0"])
  }

  @Test func theMacrospaceRootNeedsItsPath() {
    let top = conversation("2026-11-22-080000+1100", "top", live: true, location: ".")
    let rootBox = microbox(path: root)
    #expect(MailRecipients.rows(for: rootBox, conversations: [top]).isEmpty)
    #expect(
      text(MailRecipients.rows(for: rootBox, conversations: [top], macrospaceRoot: root))
        == ["arch/top 0"])
  }

  @Test func withTheRootKnownALocationMatchesExactly() {
    let stray = root + "/x/_common/fx-agents-arch"
    #expect(
      !MailRecipients.rows(for: microbox(path: stray), conversations: all).isEmpty)
    #expect(
      MailRecipients.rows(for: microbox(path: stray), conversations: all, macrospaceRoot: root)
        .isEmpty)
    #expect(
      !MailRecipients.rows(for: microbox(), conversations: all, macrospaceRoot: root).isEmpty)
  }

  @Test func theRowsOfEveryBoxAreKeyedByPath() {
    let scopekit = root + "/scopes/fx-scopekit"
    let result = MailRecipients.rows(
      boxes: [microbox(recipient: comms, to: [comms]), microbox(path: scopekit)],
      conversations: all)
    #expect(Set(result.keys) == [box, scopekit])
    #expect(result[box]?.map(\.unread) == [1, 0])
  }

  @Test func theRowsSortByNameWithinTheRestCaseBlind() {
    let list = [
      conversation("2026-11-20-000001+1100", "Zed", live: true),
      conversation("2026-11-20-000002+1100", "alpha", live: true),
      conversation("2026-11-20-000003+1100", "Mid", live: true),
    ]
    #expect(
      MailRecipients.rows(for: microbox(), conversations: list).map(\.display.text)
        == ["arch/alpha", "arch/Mid", "arch/Zed"])
  }
}
