import Foundation
import Testing

import MacroHarness

/// `provider_display_name` and `model` on a session summary (fx-microprotocol 7.17.0): cleaned
/// and cut like any untrusted text, and absent when left out.
struct ProviderNamesSummaryTests {
  @Test func aSummaryCarriesTheProviderNameAndModel() {
    let summary = HarnessSessionSummary(
      object: ["cwd": "docs", "provider_display_name": "Claude Code", "model": "claude-opus-5-5"])
    #expect(summary.providerDisplayName == "Claude Code")
    #expect(summary.model == "claude-opus-5-5")
    #expect(HarnessSessionSummary(providerDisplayName: "Z.ai", model: "m").model == "m")
  }

  @Test func aSummaryWithoutThemIsAnOlderHarnesses() {
    let summary = HarnessSessionSummary(object: ["cwd": "docs"])
    #expect(summary.providerDisplayName == nil)
    #expect(summary.model == nil)
    let odd = HarnessSessionSummary(
      object: ["cwd": "docs", "provider_display_name": "", "model": 3])
    #expect(odd.providerDisplayName == nil)
    #expect(odd.model == nil)
  }

  @Test func hostileValuesAreCleanedAndCut() {
    let summary = HarnessSessionSummary(
      object: [
        "cwd": "docs", "provider_display_name": "F\u{1B}[0mw" + String(repeating: "z", count: 80),
        "model": "a/\u{7}b" + String(repeating: "y", count: 200),
      ])
    #expect(summary.providerDisplayName?.count == 64)
    #expect(summary.providerDisplayName?.hasPrefix("F[0mw") == true)
    #expect(summary.model?.count == 128)
    #expect(summary.model?.hasPrefix("a/b") == true)
  }

  @Test func theLongestRealModelIdSurvivesWhole() {
    let id = "accounts/fireworks/models/glm-5p3-flash"
    #expect(HarnessSessionSummary(object: ["cwd": "x", "model": id]).model == id)
  }

  @Test func theNamesArePartOfEquality() {
    #expect(HarnessSessionSummary(providerDisplayName: "Z.ai") != HarnessSessionSummary())
    #expect(HarnessSessionSummary(model: "m") != HarnessSessionSummary())
  }
}
