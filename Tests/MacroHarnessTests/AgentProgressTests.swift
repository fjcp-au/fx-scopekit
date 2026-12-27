import Foundation
import MacroHarness
import Testing

/// A session summary's `progress` (the agent's own `set-progress` bar): decoded leniently,
/// so an older harness gives nil and a malformed value reads as absent.
@Suite struct AgentProgressTests {
  private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

  private func progress(_ object: [String: Any]) -> HarnessAgentProgress? {
    HarnessSessionSummary(object: ["state": "working", "progress": object]).progress
  }

  @Test func aFullProgressDecodes() {
    let p = progress([
      "done": 3, "total": 7, "label": "tests", "at": "2026-11-22 13:20:00+08:00",
    ])
    #expect(
      p
        == HarnessAgentProgress(
          done: 3, total: 7, label: "tests", at: date("2026-11-22T13:20:00+08:00")))
  }

  @Test func aLabelOnlyProgressHasNoTotal() {
    let p = progress(["done": 0, "label": "reading", "at": "2026-11-22T13:20:00+08:00"])
    #expect(p?.total == nil)
    #expect(p?.label == "reading")
    #expect(p?.fraction == nil)
  }

  @Test func wrongTypesReadAsAbsentOrNil() {
    #expect(progress(["total": 7, "label": "x"]) == nil)
    #expect(progress(["done": "3"]) == nil)
    #expect(progress(["done": true]) == nil)
    let p = progress(["done": 2, "total": "7", "label": 5, "at": "not a date"])
    #expect(p == HarnessAgentProgress(done: 2))
  }

  @Test func absentOrNotAnObjectIsNil() {
    #expect(HarnessSessionSummary(object: ["state": "idle"]).progress == nil)
    #expect(HarnessSessionSummary(object: ["progress": "3 of 7"]).progress == nil)
    #expect(HarnessSessionSummary(object: ["progress": NSNull()]).progress == nil)
    #expect(HarnessSessionSummary().progress == nil)
  }

  @Test func theSummaryKeepsItsOtherFields() {
    let summary = HarnessSessionSummary(object: [
      "state": "working", "title": "scki", "progress": ["done": 1, "total": 2],
    ])
    #expect(summary.title == "scki" && summary.state == "working")
    #expect(summary.progress?.fraction == 0.5)
  }

  @Test func theFractionIsClampedAndNeedsATotal() {
    #expect(HarnessAgentProgress(done: 3, total: 7).fraction == 3.0 / 7.0)
    #expect(HarnessAgentProgress(done: 0, total: 7).fraction == 0)
    #expect(HarnessAgentProgress(done: 9, total: 7).fraction == 1)
    #expect(HarnessAgentProgress(done: -2, total: 7).fraction == 0)
    #expect(HarnessAgentProgress(done: 3).fraction == nil)
    #expect(HarnessAgentProgress(done: 3, total: 0).fraction == nil)
    #expect(HarnessAgentProgress(done: 3, total: -1).fraction == nil)
  }

  @Test func theTextAndTheShortCount() {
    #expect(HarnessAgentProgress(done: 3, total: 7, label: "tests").text == "3 of 7 · tests")
    #expect(HarnessAgentProgress(done: 3, total: 7).text == "3 of 7")
    #expect(HarnessAgentProgress(done: 0, label: "tests").text == "tests")
    #expect(HarnessAgentProgress(done: 4).text == "4 done")
    #expect(HarnessAgentProgress(done: 3, total: 7, label: "tests").spoken == "3 of 7, tests")
    #expect(HarnessAgentProgress(done: 3, total: 7).spoken == "3 of 7")
    #expect(HarnessAgentProgress(done: 3, total: 7, label: "tests").short == "3/7")
    #expect(HarnessAgentProgress(done: 3, label: "tests").short == "")
  }

  @Test func itGoesStaleAtThirtyMinutes() {
    let at = date("2026-11-22T13:00:00+08:00")
    let p = HarnessAgentProgress(done: 1, total: 2, at: at)
    #expect(HarnessAgentProgress.staleAfter == 1800)
    #expect(!p.isStale(now: at))
    #expect(!p.isStale(now: at.addingTimeInterval(1799)))
    #expect(p.isStale(now: at.addingTimeInterval(1800)))
    #expect(p.isStale(now: at.addingTimeInterval(86_400)))
    #expect(!p.isStale(now: at.addingTimeInterval(-60)), "a clock behind the agent's is not stale")
  }

  @Test func aStaleBarSaysWhyInWords() {
    let at = date("2026-11-22T13:00:00+08:00")
    let p = HarnessAgentProgress(done: 1, total: 2, at: at)
    #expect(HarnessAgentProgress.staleWords == "not updated for 30 minutes")
    #expect(p.staleWordsWhenStale(now: at) == nil)
    #expect(p.staleWordsWhenStale(now: at.addingTimeInterval(1800)) == "not updated for 30 minutes")
  }

  @Test func withoutATimeItIsNeverStale() {
    let p = HarnessAgentProgress(done: 1, total: 2)
    #expect(!p.isStale(now: Date(timeIntervalSince1970: 4_000_000_000)))
  }
}
