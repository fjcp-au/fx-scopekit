import Foundation
import Testing

@testable import MicroProtocol

/// 175622: the limits part of the composer's status line.
struct ComposerLimitsTests {
  private let now = Date(timeIntervalSince1970: 1_000_000)

  private func limits(
    _ source: String = "claude-subscription", five: Double? = 0.24, week: Double? = 0.61,
    fiveStatus: String? = nil
  ) -> MicaUsageLimits {
    MicaUsageLimits(
      source: source, observedAt: now,
      windows: [
        .init(
          name: "five_hour", utilization: five, resetsAt: now.addingTimeInterval(3600),
          status: fiveStatus),
        .init(name: "seven_day", utilization: week, resetsAt: now.addingTimeInterval(86400)),
      ])
  }

  private func accounts(active: String = "anthropic1") -> ClaudeAccounts {
    ClaudeAccounts(accounts: [
      .init(name: "anthropic1", active: active == "anthropic1", usage: limits(five: 0.1, week: 0.2)),
      .init(name: "anthropic2", active: active == "anthropic2", usage: limits(five: 0.3, week: 0.4)),
      .init(name: "anthropic3", active: false, usage: nil),
    ])
  }

  @Test func aChainNamingAnotherAccountGivesThatAccountsFigures() {
    let result = ComposerLimits.forAgent(
      provider: "claude-code", account: "anthropic2", accounts: accounts(), board: [])
    #expect(result == .figures(limits(five: 0.3, week: 0.4)))
  }

  @Test func theClaudeCodeFamilyIsRecognizedByItsLabel() {
    for provider in ["claude-code", "claude-code-opus", "claude-code/opus", "Claude-Code/Opus"] {
      #expect(ComposerLimits.isClaudeCode(provider), "\(provider)")
      #expect(
        ComposerLimits.forAgent(
          provider: provider, account: "anthropic2", accounts: accounts(), board: [])
          == .figures(limits(five: 0.3, week: 0.4)), "\(provider)")
    }
    #expect(!ComposerLimits.isClaudeCode("anthropic-opus"))
    #expect(!ComposerLimits.isClaudeCode("claude-codex"))
    let entry = limits("anthropic-opus")
    #expect(
      ComposerLimits.forAgent(
        provider: "anthropic-opus", account: nil, accounts: accounts(), board: [entry])
        == .figures(entry))
  }

  @Test func anotherProviderGivesItsBoardEntryOrNotReported() {
    let entry = limits("other")
    #expect(
      ComposerLimits.forAgent(provider: "other", account: nil, accounts: accounts(), board: [])
        == .notReported)
    #expect(
      ComposerLimits.forAgent(
        provider: "other", account: nil, accounts: accounts(), board: [limits(), entry])
        == .figures(entry))
  }

  @Test func anAccountWithNoFiguresGivesNotReported() {
    #expect(
      ComposerLimits.forAgent(
        provider: "claude-code", account: "anthropic3", accounts: accounts(), board: [limits()])
        == .notReported)
  }

  @Test func aClaudeChainWithNoAccountGivesTheActiveAccountsFiguresOrNotReported() {
    #expect(
      ComposerLimits.forAgent(
        provider: "claude-code", account: nil, accounts: accounts(active: "anthropic2"), board: [])
        == .figures(limits(five: 0.3, week: 0.4)))
    let none = ClaudeAccounts(accounts: [.init(name: "a", usage: limits())])
    #expect(
      ComposerLimits.forAgent(provider: "claude-code", account: nil, accounts: none, board: [])
        == .notReported)
  }

  @Test func withoutAClaudeAccountsLineTheBoardsSubscriptionEntryIsUsed() {
    #expect(
      ComposerLimits.forAgent(provider: "claude-code", account: nil, accounts: nil, board: [limits()])
        == .figures(limits()))
  }

  @Test func compactGivesTheNearestTheCapFirst() {
    let lines = UsageGauge(limits(), now: now).compact(2)
    #expect(lines.map(\.compactText) == ["wk 61%", "5h 24%"])
    #expect(UsageGauge(limits(five: 0.95), now: now).compact(2).first?.level == .warning)
    #expect(UsageGauge(limits(five: 0.24), now: now).compact(1).count == 1)
  }

  @Test func aRejectedWindowWithNoShareComesBeforeOneAt61() {
    let rejected = limits(five: nil, fiveStatus: "rejected")
    let lines = UsageGauge(rejected, now: now).compact(2)
    #expect(lines.map(\.compactText) == ["5h", "wk 61%"])
    #expect(lines.first?.level == .error)
  }

  @Test func aWindowResetSinceReadsReset() {
    let later = now.addingTimeInterval(7200)
    let lines = UsageGauge(limits(), now: later).compact(2)
    #expect(lines.map(\.compactText) == ["wk 61%", "5h reset"])
  }

  @Test func theShortNames() {
    #expect(UsageGauge.shortLabel("five_hour") == "5h")
    #expect(UsageGauge.shortLabel("seven_day") == "wk")
    #expect(UsageGauge.shortLabel("seven_day_opus") == "wk Opus")
    #expect(UsageGauge.shortLabel("seven_day_sonnet") == "wk Sonnet")
  }

  @Test func spokenWordsNameTheWindowsOrSayNoneReported() {
    #expect(ComposerLimits.figures(limits()).spoken(now: now) == "weekly 61%, 5-hour 24%")
    #expect(ComposerLimits.notReported.spoken(now: now) == "no usage limits reported")
    let later = now.addingTimeInterval(7200)
    #expect(ComposerLimits.figures(limits()).spoken(now: later) == "weekly 61%, 5-hour reset")
  }
}
