import Foundation
import Testing

import MacroHarness

/// `account` on a session summary (fx-microprotocol 6.17.0): cleaned and cut like any
/// untrusted text, and absent when left out.
struct AccountSummaryTests {
  @Test func aSummaryCarriesTheAccount() {
    #expect(HarnessSessionSummary(object: ["cwd": "docs", "account": "work"]).account == "work")
    #expect(HarnessSessionSummary(cwd: "docs", account: "work").account == "work")
    #expect(HarnessSessionSummary(object: ["cwd": "docs"]).account == nil)
    #expect(HarnessSessionSummary(object: ["cwd": "docs", "account": ""]).account == nil)
    #expect(HarnessSessionSummary(object: ["cwd": "docs", "account": 3]).account == nil)
  }

  @Test func aHostileSummaryAccountIsCleaned() {
    let summary = HarnessSessionSummary(
      object: ["cwd": "docs", "account": "w\u{1B}[0mo\u{7}rk" + String(repeating: "z", count: 40)])
    #expect(summary.account == "w[0mork" + String(repeating: "z", count: 25))
    #expect(summary.account?.count == 32)
  }

  @Test func theAccountIsPartOfEquality() {
    #expect(HarnessSessionSummary(account: "work") != HarnessSessionSummary())
  }
}
