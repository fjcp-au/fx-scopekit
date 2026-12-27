import Foundation
import Testing

@testable import MacsSharedCore
@testable import MicroProtocol

/// The Providers row (arch's providers-item design): the active account and the window that
/// limits it, the emergency words, and the greyed row with no figures.
struct ProvidersRowTests {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)
  private var later: Date { now.addingTimeInterval(3_600) }

  private func limits(
    status: String? = nil, limiting: String? = nil, windows: [(String, Double?)]
  ) -> MicaUsageLimits {
    MicaUsageLimits(
      source: MicaUsageLimits.claudeSubscription, observedAt: now, status: status,
      limitingWindow: limiting,
      windows: windows.map {
        MicaUsageLimits.Window(name: $0.0, utilization: $0.1, resetsAt: later)
      })
  }

  private func row(
    accounts: ClaudeAccounts? = nil, usage: MicaUsageLimits? = nil, count: Int = 0,
    provider: String? = nil
  ) -> ProvidersRow {
    ProvidersRow(
      accounts: accounts, usage: usage, emergencyCount: count, emergencyProvider: provider,
      now: now, timeZone: TimeZone(identifier: "Australia/Melbourne")!)
  }

  @Test func theActiveAccountAndItsLimitingWindow() {
    let figures = limits(limiting: "five_hour", windows: [("five_hour", 0.42), ("seven_day", 0.7)])
    let accounts = ClaudeAccounts(accounts: [
      .init(name: "anthropic", active: false),
      .init(name: "anthropic2", active: true, usage: figures),
    ])
    let r = row(accounts: accounts)
    #expect(r.text == "Inference · anthropic2 · 5-hour 42%")
    #expect(r.tint == .normal)
    #expect(!r.isGreyed)
  }

  @Test func withNoLimitingWindowTheHighestShareShows() {
    let figures = limits(windows: [("five_hour", 0.42), ("seven_day", 0.7)])
    #expect(row(usage: figures).text == "Inference · Weekly 70%")
  }

  @Test func theBoardsFiguresAreUsedWhenTheActiveAccountHasNone() {
    let accounts = ClaudeAccounts(accounts: [.init(name: "default", active: true)])
    let board = limits(windows: [("five_hour", 0.1)])
    #expect(row(accounts: accounts, usage: board).text == "Inference · default · 5-hour 10%")
  }

  @Test func theNavigationStateWordsTheCap() {
    let near = row(usage: limits(windows: [("five_hour", 0.85)])).navState
    #expect(near.words == "Near the cap")
    #expect(near.level2 == .resting)
    let capped = row(usage: limits(status: "rejected", windows: [("five_hour", 0.5)])).navState
    #expect(capped.words.hasPrefix("At the cap"))
    #expect(row(usage: limits(windows: [("five_hour", 0.1)])).navState.words == "Normal")
    #expect(row(count: 2, provider: "fireworks").navState.words == "Emergency in use")
  }

  @Test func theTintFollowsTheGaugeRule() {
    #expect(row(usage: limits(windows: [("five_hour", 0.85)])).tint == .warning)
    #expect(row(usage: limits(status: "rejected", windows: [("five_hour", 0.5)])).tint == .error)
  }

  @Test func noFiguresIsTheTitleAloneAndGrey() {
    let r = row()
    #expect(r.text == ProvidersRow.rowTitle)
    #expect(ProvidersRow.title == "Providers")
    #expect(r.isGreyed)
    #expect(r.tint == .normal)
  }

  @Test func anAccountWithNoFiguresNamesItselfAndStaysGrey() {
    let r = row(accounts: ClaudeAccounts(accounts: [.init(name: "default", active: true)]))
    #expect(r.text == "Inference · default")
    #expect(r.isGreyed)
  }

  @Test func noOrSeveralActiveAccountsNameNone() {
    let figures = limits(windows: [("five_hour", 0.3)])
    let none = ClaudeAccounts(accounts: [.init(name: "a"), .init(name: "b")])
    let two = ClaudeAccounts(accounts: [.init(name: "a", active: true), .init(name: "b", active: true)])
    #expect(row(accounts: none, usage: figures).text == "Inference · 5-hour 30%")
    #expect(row(accounts: two, usage: figures).text == "Inference · 5-hour 30%")
  }

  @Test func agentsOnTheEmergencyProviderReplaceTheFiguresInRed() {
    let figures = limits(windows: [("five_hour", 0.3)])
    let r = row(usage: figures, count: 3, provider: "fireworks")
    #expect(r.text == "Inference · 3 on fireworks")
    #expect(r.tint == .error)
    #expect(!r.isGreyed)
  }

  @Test func theEmergencyWordsWorkWithoutAProviderName() {
    #expect(row(count: 1).text == "Inference · 1 on emergency provider")
    #expect(row(count: 2, provider: "").text == "Inference · 2 on emergency provider")
  }

  /// On purpose: the row still names the window, without a share, and is not greyed.
  @Test func aWindowThatHasResetShowsNoShareAndTheRowIsNotGreyedOnPurpose() {
    let reset = MicaUsageLimits(
      source: MicaUsageLimits.claudeSubscription, observedAt: now,
      windows: [
        MicaUsageLimits.Window(
          name: "five_hour", utilization: 0.9, resetsAt: now.addingTimeInterval(-60))
      ])
    #expect(row(usage: reset).text == "Inference · 5-hour")
    #expect(!row(usage: reset).isGreyed)
  }
}
