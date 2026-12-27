import Foundation
import MacroHarness
import Testing

/// `standing` on a summary (maha item 085817, design step scki-1): sent only when true, so
/// absent reads as false; a file agent carries it under `agent_summary`.
@Suite struct StandingTests {
  @Test func aSummaryReadsStanding() {
    #expect(HarnessSessionSummary(object: ["state": "idle", "standing": true]).standing)
    #expect(!HarnessSessionSummary(object: ["state": "idle"]).standing, "absent is false")
    #expect(!HarnessSessionSummary(object: ["standing": false]).standing)
  }

  @Test func aFieldOfTheWrongTypeReadsAsAbsent() {
    #expect(!HarnessSessionSummary(object: ["standing": "yes"]).standing)
    #expect(!HarnessSessionSummary(object: ["standing": 1]).standing)
  }

  @Test func standingIsPartOfTheSummary() {
    #expect(HarnessSessionSummary(object: ["standing": true]) != HarnessSessionSummary(object: [:]))
    #expect(HarnessSessionSummary(state: "idle", standing: true).standing)
  }

  @Test func standingIsIndependentOfStayAwake() {
    let both = HarnessSessionSummary(object: ["stay_awake": true, "standing": true])
    #expect(both.stayAwake && both.standing)
    let awakeOnly = HarnessSessionSummary(object: ["stay_awake": true])
    #expect(awakeOnly.agentStaysAwake && !awakeOnly.agentIsStanding)
    let standingOnly = HarnessSessionSummary(object: ["standing": true])
    #expect(standingOnly.agentIsStanding && !standingOnly.agentStaysAwake)
  }

  @Test func aFileAgentsFlagIsItsAgentSummarys() {
    let standing = HarnessSessionSummary(object: [
      "agent": "standing", "agent_summary": ["state": "idle", "standing": true],
    ])
    #expect(!standing.standing, "the file session's own summary has no flag")
    #expect(standing.agentIsStanding)
    #expect(!HarnessSessionSummary(object: ["agent": "plain"]).agentIsStanding)
    let folder = HarnessSessionSummary(object: ["state": "idle", "standing": true])
    #expect(folder.agentIsStanding, "a folder agent's own summary says")
  }

  @Test func aSessionUpdateCarriesStandingWhole() {
    let on = HarnessMessage(
      line: #"{"type":"session-updated","session":"s1","summary":{"state":"idle","standing":true}}"#)
    let off = HarnessMessage(
      line: #"{"type":"session-updated","session":"s1","summary":{"state":"idle"}}"#)
    guard case .sessionUpdated(_, let first)? = on, case .sessionUpdated(_, let second)? = off
    else {
      Issue.record("not session-updated lines")
      return
    }
    #expect(first.standing)
    #expect(!second.standing, "a later update without the field clears it")
  }
}
