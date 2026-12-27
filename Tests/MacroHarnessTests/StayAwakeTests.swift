import Foundation
import MacroHarness
import Testing

/// Stay Awake (the 2026-11-27 asleep design): `stay_awake` and `can_stay_awake` on a
/// summary, sent only when true; a file agent carries them under `agent_summary`.
@Suite struct StayAwakeTests {
  @Test func aSummaryReadsTheFlags() {
    let on = HarnessSessionSummary(object: [
      "state": "idle", "stay_awake": true, "can_stay_awake": true,
    ])
    #expect(on.stayAwake)
    #expect(on.canStayAwake)
    let plain = HarnessSessionSummary(object: ["state": "idle"])
    #expect(!plain.stayAwake, "absent is not stay-awake")
    #expect(!plain.canStayAwake, "absent is an older MICA")
    let off = HarnessSessionSummary(object: ["stay_awake": false, "can_stay_awake": false])
    #expect(!off.stayAwake)
    #expect(!off.canStayAwake)
  }

  @Test func aFieldOfTheWrongTypeReadsAsAbsent() {
    let odd = HarnessSessionSummary(object: ["stay_awake": "yes", "can_stay_awake": 1])
    #expect(!odd.stayAwake)
    #expect(!odd.canStayAwake)
  }

  @Test func theFlagsArePartOfTheSummary() {
    #expect(
      HarnessSessionSummary(object: ["stay_awake": true]) != HarnessSessionSummary(object: [:]))
    #expect(
      HarnessSessionSummary(object: ["can_stay_awake": true])
        != HarnessSessionSummary(object: [:]))
  }

  @Test func theInitTakesThemAtTheEndWithDefaults() {
    let summary = HarnessSessionSummary(state: "idle", stayAwake: true, canStayAwake: true)
    #expect(summary.stayAwake)
    #expect(summary.canStayAwake)
    #expect(!HarnessSessionSummary(state: "idle").stayAwake)
  }

  @Test func aFileAgentsFlagsAreItsAgentSummarys() {
    let awake = HarnessSessionSummary(object: [
      "agent": "awake",
      "agent_summary": ["state": "idle", "stay_awake": true, "can_stay_awake": true],
    ])
    #expect(!awake.stayAwake, "the file session's own summary has no flag")
    #expect(awake.agentSummary?.stayAwake == true)
    #expect(awake.agentStaysAwake)
    #expect(awake.agentCanStayAwake)
    let asleep = HarnessSessionSummary(object: ["agent": "asleep"])
    #expect(!asleep.agentStaysAwake)
    #expect(!asleep.agentCanStayAwake)
    let folder = HarnessSessionSummary(object: [
      "state": "idle", "stay_awake": true, "can_stay_awake": true,
    ])
    #expect(folder.agentStaysAwake, "a folder agent's own summary says")
    #expect(folder.agentCanStayAwake)
  }

  @Test func aSessionUpdateCarriesTheFlagWhole() {
    let on = HarnessMessage(
      line:
        #"{"type":"session-updated","session":"s1","summary":{"state":"idle","stay_awake":true,"can_stay_awake":true}}"#
    )
    let off = HarnessMessage(
      line: #"{"type":"session-updated","session":"s1","summary":{"state":"idle","can_stay_awake":true}}"#
    )
    guard case .sessionUpdated(_, let first)? = on, case .sessionUpdated(_, let second)? = off
    else {
      Issue.record("not session-updated: \(String(describing: on)), \(String(describing: off))")
      return
    }
    #expect(first.stayAwake)
    #expect(!second.stayAwake, "each summary replaces the last whole: the flag taken off is absent")
    #expect(second.canStayAwake)
  }

  @Test func theLinesAreMICAsCommands() {
    #expect(HarnessStayAwake.line(setting: true) == "/stay-awake-on")
    #expect(HarnessStayAwake.line(setting: false) == "/stay-awake-off")
  }
}
