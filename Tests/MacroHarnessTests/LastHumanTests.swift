import Foundation
import MacroHarness
import Testing

/// `last_human` on a conversation, and the "most recently spoken to" ranking built on it.
struct LastHumanTests {
  private func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

  private func conversation(
    _ id: String, active: Double? = nil, human: Double? = nil
  ) -> HarnessConversation {
    HarnessConversation(
      location: "ms", id: id, lastActive: active.map(date), lastHuman: human.map(date))
  }

  @Test func lastHumanDecodesAsEpochSeconds() {
    let line =
      #"{"type":"conversations","req":"c","items":["#
      + #"{"location":"ms","id":"a","stamp":"a","short":"a","last_active":1793833200,"last_human":1793830000.5,"active_elsewhere":false},"#
      + #"{"location":"ms","id":"b","stamp":"b","short":"b","last_active":1793833200,"active_elsewhere":false},"#
      + #"{"location":"ms","id":"c","stamp":"c","short":"c","last_human":"soon","active_elsewhere":false}]}"#
    guard case .conversations(_, let items)? = HarnessMessage(line: line) else {
      Issue.record("not a conversations reply")
      return
    }
    #expect(items[0].lastHuman == date(1_793_830_000.5))
    #expect(items[0].lastActive == date(1_793_833_200))
    #expect(items[1].lastHuman == nil, "sent only when there is one")
    #expect(items[2].lastHuman == nil, "a value that isn't a number is none")
  }

  @Test func anOldListWithNoLastHumanDecodesAsBefore() {
    let line =
      #"{"type":"conversations","req":"c","items":["#
      + #"{"location":"ms","id":"a","stamp":"a","short":"a","last_active":1793833200,"active_elsewhere":false}]}"#
    #expect(
      HarnessMessage(line: line)
        == .conversations(
          req: "c",
          items: [
            HarnessConversation(
              location: "ms", id: "a", stamp: "a", short: "a", lastActive: date(1_793_833_200))
          ]))
  }

  @Test func lastHumanIsPartOfEquality() {
    #expect(conversation("a", human: 1) != conversation("a", human: 2))
    #expect(conversation("a", human: 1) != conversation("a"))
  }

  @Test func theNewerLastHumanRanksFirstWhateverTheLastActive() {
    let spoken = conversation("spoken", active: 100, human: 900)
    let busy = conversation("busy", active: 5000, human: 800)
    #expect(spoken.isSpokenToMoreRecently(than: busy))
    #expect(!busy.isSpokenToMoreRecently(than: spoken))
  }

  @Test func oneWithALastHumanRanksAboveEveryOneWithout() {
    let spoken = conversation("spoken", active: 100, human: 1)
    let mailBusy = conversation("mail", active: 9000)
    #expect(spoken.isSpokenToMoreRecently(than: mailBusy))
    #expect(!mailBusy.isSpokenToMoreRecently(than: spoken))
  }

  @Test func withoutLastHumanTheLastActiveRanks() {
    let newer = conversation("newer", active: 200)
    let older = conversation("older", active: 100)
    let unknown = conversation("unknown")
    #expect(newer.isSpokenToMoreRecently(than: older))
    #expect(!older.isSpokenToMoreRecently(than: newer))
    #expect(older.isSpokenToMoreRecently(than: unknown), "a nil lastActive ranks last")
    #expect(!unknown.isSpokenToMoreRecently(than: older))
  }

  @Test func equalConversationsRankNeitherWay() {
    let a = conversation("a", active: 5, human: 7)
    let b = conversation("b", active: 5, human: 7)
    #expect(!a.isSpokenToMoreRecently(than: b) && !b.isSpokenToMoreRecently(than: a))
    let c = conversation("c"), d = conversation("d")
    #expect(!c.isSpokenToMoreRecently(than: d) && !d.isSpokenToMoreRecently(than: c))
  }

  @Test func theMostRecentlySpokenToAcrossSeveralListsIsFound() {
    let macA = [conversation("a1", active: 9000), conversation("a2", active: 10, human: 500)]
    let macB = [conversation("b1", active: 20, human: 700), conversation("b2", active: 8000)]
    #expect(HarnessConversation.mostRecentlySpokenTo(macA + macB)?.id == "b1")
    #expect(HarnessConversation.mostRecentlySpokenTo(macA)?.id == "a2")
  }

  @Test func withNoneSpokenToTheLastActiveDecides() {
    let items = [conversation("old", active: 10), conversation("new", active: 30)]
    #expect(HarnessConversation.mostRecentlySpokenTo(items)?.id == "new")
  }

  @Test func noConversationsHaveNoMostRecent() {
    #expect(HarnessConversation.mostRecentlySpokenTo([HarnessConversation]()) == nil)
    #expect(HarnessConversation.rankedBySpokenTo([HarnessConversation]()).isEmpty)
  }

  @Test func tiesKeepTheFirst() {
    let items = [conversation("first", human: 5), conversation("second", human: 5)]
    #expect(HarnessConversation.mostRecentlySpokenTo(items)?.id == "first")
  }

  @Test func rankingOrdersSpokenToThenByLastActiveAndKeepsTiesInOrder() {
    let items = [
      conversation("none"),
      conversation("mail-new", active: 300),
      conversation("spoken-old", active: 1, human: 100),
      conversation("mail-old", active: 200),
      conversation("spoken-new", active: 2, human: 400),
      conversation("tie-1", active: 50),
      conversation("tie-2", active: 50),
    ]
    #expect(
      HarnessConversation.rankedBySpokenTo(items).map(\.id) == [
        "spoken-new", "spoken-old", "mail-new", "mail-old", "tie-1", "tie-2", "none",
      ])
  }
}
