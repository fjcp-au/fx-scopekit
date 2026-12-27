import Testing

@testable import MacroHarness

/// A summary's `home` and `tier` (fx-microprotocol 6.8.0).
struct SummaryHomeTierTests {
  @Test func theSummaryCarriesTheHomeBesideTheCwd() {
    let summary = HarnessSessionSummary(object: ["cwd": "docs", "home": "tools/x", "tier": "large"])
    #expect(summary.cwd == "docs")
    #expect(summary.home == "tools/x")
    #expect(summary.tier == "large")
  }

  @Test func anOlderHarnessSendsNeitherAndAnEmptyOrWrongOneIsAbsent() {
    let older = HarnessSessionSummary(object: ["cwd": "docs"])
    #expect(older.home == nil)
    #expect(older.tier == nil)
    let odd = HarnessSessionSummary(object: ["home": "", "tier": 3])
    #expect(odd.home == nil)
    #expect(odd.tier == nil)
    #expect(older == HarnessSessionSummary(cwd: "docs"))
  }

  @Test func theHomeIsPartOfEquality() {
    #expect(HarnessSessionSummary(home: "a") != HarnessSessionSummary())
    #expect(HarnessSessionSummary(tier: "small") != HarnessSessionSummary())
  }
}
