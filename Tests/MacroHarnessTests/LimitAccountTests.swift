import Foundation
import MacsSharedCore
import Testing

@testable import MacroHarness

/// The Claude account a limit was hit on (item 121617 scki-1; mitp 6.18.0 and 6.22.0).
struct LimitAccountTests {
  @Test func theSummarysLimitCarriesItsAccount() {
    let summary = HarnessSessionSummary(object: [
      "limit": ["kind": "window", "resets_at": 1_800_000_000, "account": "anthropic2"]
    ])
    #expect(summary.limit?.account == "anthropic2")
  }

  @Test func aLimitWithNoAccountHasNone() {
    let summary = HarnessSessionSummary(object: ["limit": ["kind": "window"]])
    #expect(summary.limit?.account == nil)
  }

  @Test func theAccountIsDisplayCleaned() {
    let summary = HarnessSessionSummary(object: ["limit": ["kind": "window", "account": "a\u{202E}b"]])
    #expect(summary.limit?.account == UntrustedText.display("a\u{202E}b"))
  }

  @Test func theAccountFollowsTheKindInBrackets() {
    let utc = TimeZone(identifier: "UTC")!
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let at = now.addingTimeInterval(3600)
    let time = LimitStatus.timeText(at, now: now, timeZone: utc)
    #expect(
      LimitStatus(kind: .window, resetsAt: at, account: "anthropic2").words(now: now, timeZone: utc)
        == "Limited (anthropic2) · until \(time)")
    #expect(
      LimitStatus(kind: .credit, account: "a").words() == "Limited (a) · out of credit")
    #expect(
      LimitStatus(kind: .credit, emergency: true, account: "a").words()
        == "Limited (a) · emergency provider out of credit")
    #expect(LimitStatus(kind: .cap, account: "a").words() == "Limited (a) · at its spending cap")
    #expect(LimitStatus(kind: .window, account: "a").words() == "Limited (a)")
  }

  @Test func theBaseAccountShowsAsAnthropic1() {
    #expect(LimitStatus(kind: .credit, account: "default").words() == "Limited (anthropic1) · out of credit")
    #expect(LimitStatus(kind: .window, account: "default").words() == "Limited (anthropic1)")
    #expect(ClaudeAccountName.shown("default") == "anthropic1")
    #expect(ClaudeAccountName.shown("anthropic2") == "anthropic2")
    #expect(ClaudeAccountName.shown("anthropic") == "anthropic")
    #expect(LimitStatus(kind: .window, account: "anthropic2").words() == "Limited (anthropic2)")
  }

  @Test func noAccountOrAnEmptyOneLeavesTheWordsAsTheyWere() {
    #expect(LimitStatus(kind: .credit).words() == "Limited · out of credit")
    #expect(LimitStatus(kind: .credit, account: "").words() == "Limited · out of credit")
    #expect(LimitStatus(kind: .other).words() == "Limited")
  }

  @Test func aHeldEntryOnTheBaseAccountSaysAnthropic1() {
    let entry = ResumeEntry(
      microspace: "m", stamp: "s", why: .limited, state: .held, reason: .rejected,
      resetsAt: 1_800_003_600, account: "default")
    let words = ResumeSnapshot(state: .running).words(
      for: entry, now: Date(timeIntervalSince1970: 1_800_000_000),
      timeZone: TimeZone(identifier: "UTC")!)
    #expect(words.hasPrefix("Held until the usage limit (anthropic1) resets, at "))
  }

  @Test func aLimitedEntrysWordsNameItsAccount() {
    let utc = TimeZone(identifier: "UTC")!
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let reset = 1_800_003_600
    let snapshot = ResumeSnapshot(state: .running)
    let named = ResumeEntry(
      microspace: "m", stamp: "s", why: .limited, state: .held, reason: .rejected,
      resetsAt: reset, account: "anthropic2")
    let plain = ResumeEntry(
      microspace: "m", stamp: "s", why: .limited, state: .held, reason: .rejected,
      resetsAt: reset)
    let withName = snapshot.words(for: named, now: now, timeZone: utc)
    let without = snapshot.words(for: plain, now: now, timeZone: utc)
    #expect(withName.hasPrefix("Held until the usage limit (anthropic2) resets, at "))
    #expect(without.hasPrefix("Held until the usage limit resets, at "))
    #expect(withName.replacingOccurrences(of: " (anthropic2)", with: "") == without)
  }

  @Test func theResumeEntryCarriesItsAccount() {
    let entry = ResumeEntry(object: [
      "microspace": "m", "stamp": "s", "account": "anthropic2",
    ])
    #expect(entry?.account == "anthropic2")
    #expect(ResumeEntry(object: ["microspace": "m", "stamp": "s"])?.account == nil)
  }
}
