import Foundation
import MacroHarness
import Testing

/// Starred agents (fx-microprotocol 6.5.0, `docs/star-agents.md`): `starred` on a summary and on
/// an inactive agent's `conversations` item, sent only when true; and the shared ordering.
@Suite struct StarredTests {
  // MARK: The summary

  @Test func aSummaryReadsTheStar() {
    #expect(HarnessSessionSummary(object: ["state": "idle", "starred": true]).isStarred)
    #expect(!HarnessSessionSummary(object: ["state": "idle"]).isStarred, "absent is not starred")
    #expect(!HarnessSessionSummary(object: ["starred": false]).isStarred)
    #expect(
      !HarnessSessionSummary(object: ["starred": "yes"]).isStarred,
      "a field of the wrong type reads as absent")
    #expect(
      HarnessSessionSummary(object: ["starred": true])
        != HarnessSessionSummary(object: [:]), "the star is part of the summary")
  }

  @Test func aFileAgentsStarIsItsAgentSummarys() {
    let awake = HarnessSessionSummary(object: [
      "agent": "awake", "agent_summary": ["state": "idle", "starred": true],
    ])
    #expect(!awake.isStarred, "the file session's own summary has no star")
    #expect(awake.agentSummary?.isStarred == true)
    #expect(awake.agentIsStarred)
    let asleep = HarnessSessionSummary(object: ["agent": "asleep"])
    #expect(!asleep.agentIsStarred)
    let folder = HarnessSessionSummary(object: ["state": "idle", "starred": true])
    #expect(folder.agentIsStarred, "a folder agent's own summary says")
  }

  @Test func aSessionUpdateCarriesTheStarWhole() {
    let on = HarnessMessage(
      line: #"{"type":"session-updated","session":"s1","summary":{"state":"idle","starred":true}}"#)
    let off = HarnessMessage(
      line: #"{"type":"session-updated","session":"s1","summary":{"state":"idle"}}"#)
    guard case .sessionUpdated(_, let starred)? = on, case .sessionUpdated(_, let plain)? = off
    else {
      Issue.record("not session-updated: \(String(describing: on)), \(String(describing: off))")
      return
    }
    #expect(starred.isStarred)
    #expect(!plain.isStarred, "each summary replaces the last whole: the star taken off is absent")
  }

  // MARK: The conversations list

  @Test func anInactiveAgentsItemReadsTheStar() {
    let reply = HarnessMessage(
      line: #"{"type":"conversations","req":"c1","items":["#
        + #"{"location":"ms","id":"a","stamp":"a","short":"a","active_elsewhere":false,"starred":true},"#
        + #"{"location":"ms","id":"b","stamp":"b","short":"b","active_elsewhere":false},"#
        + #"{"location":"ms","id":"c","stamp":"c","short":"c","active_elsewhere":false,"starred":false}"#
        + #"]}"#)
    guard case .conversations(_, let items)? = reply else {
      Issue.record("not a conversations reply: \(String(describing: reply))")
      return
    }
    #expect(items.map(\.isStarred) == [true, false, false])
    #expect(
      HarnessConversation(location: "ms", id: "a", isStarred: true)
        != HarnessConversation(location: "ms", id: "a"))
  }

  @Test func anInactiveAgentsItemReadsStayAwake() {
    let reply = HarnessMessage(
      line: #"{"type":"conversations","req":"c1","items":["#
        + #"{"location":"ms","id":"a","stamp":"a","short":"a","active_elsewhere":false,"stay_awake":true},"#
        + #"{"location":"ms","id":"b","stamp":"b","short":"b","active_elsewhere":false}"#
        + #"]}"#)
    guard case .conversations(_, let items)? = reply else {
      Issue.record("not a conversations reply: \(String(describing: reply))")
      return
    }
    #expect(items.map(\.stayAwake) == [true, false])
    #expect(items.map(\.isStarred) == [false, false])
  }

  // MARK: The order

  @Test func starredAgentsComeFirstAndEachGroupKeepsItsOrder() {
    let rows: [(name: String, star: Bool)] = [
      ("a", false), ("b", true), ("c", false), ("d", true), ("e", false),
    ]
    let sorted = HarnessStarred.starredFirst(rows) { $0.star }
    #expect(sorted.map(\.name) == ["b", "d", "a", "c", "e"])
  }

  @Test func withNoneStarredTheOrderIsUnchanged() {
    let names = ["x", "y", "z"]
    #expect(HarnessStarred.starredFirst(names) { _ in false } == names)
    #expect(HarnessStarred.starredFirst(names) { _ in true } == names)
    #expect(HarnessStarred.starredFirst([String]()) { _ in true } == [])
  }
}
