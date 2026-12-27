import Foundation

/// The usage limits the composer's status line shows for one agent (175622, design 104154): the
/// figures of the account the agent runs on, or that none are reported. A display only.
public enum ComposerLimits: Equatable, Sendable {
  case figures(MicaUsageLimits)
  case notReported

  /// The provider name of a Claude Code agent.
  public static let claudeCode = "claude-code"

  /// The figures for an agent on `provider`, with the chain's `account` (nil when it names none):
  /// - `claude-code` with an account: that account's `usage` in `accounts`, else `.notReported`
  /// - `claude-code` without one, and a `claude-accounts` line: the active account's, else `.notReported`
  /// - `claude-code` and no `claude-accounts` line (an older harness): the board's `claude-subscription`
  /// - any other provider: the board's entry whose `source` is the provider's name, else `.notReported`
  public static func forAgent(
    provider: String, account: String?, accounts: ClaudeAccounts?, board: [MicaUsageLimits]
  ) -> ComposerLimits {
    guard isClaudeCode(provider) else {
      return board.first { $0.source == provider }.map(ComposerLimits.figures) ?? .notReported
    }
    guard let accounts else {
      return board.first { $0.source == MicaUsageLimits.claudeSubscription }
        .map(ComposerLimits.figures) ?? .notReported
    }
    let named = account.map { accounts.account(named: $0) } ?? accounts.active
    return named?.usage.map(ComposerLimits.figures) ?? .notReported
  }

  /// Whether `provider` is Claude Code's family: the part before the first `/`, lowercased, is
  /// `claude-code` or starts with `claude-code-` (`claude-code-opus`, `claude-code/opus`).
  public static func isClaudeCode(_ provider: String) -> Bool {
    let family = provider.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
      .first.map { $0.lowercased() } ?? ""
    return family == claudeCode || family.hasPrefix(claudeCode + "-")
  }

  /// The words shown when nothing is reported.
  public static let notReportedText = "no limits reported"

  /// The compact windows at `now`, nearest the cap first, at most `count`; empty when not reported.
  public func compact(_ count: Int = 2, now: Date = Date(), timeZone: TimeZone = .current)
    -> [UsageGauge.Line]
  {
    switch self {
    case .figures(let limits): UsageGauge(limits, now: now, timeZone: timeZone).compact(count)
    case .notReported: []
    }
  }

  /// The spoken form: `5-hour 24%, weekly 61%`, or `no usage limits reported`.
  public func spoken(now: Date = Date(), timeZone: TimeZone = .current) -> String {
    let lines = compact(2, now: now, timeZone: timeZone)
    guard !lines.isEmpty else { return "no usage limits reported" }
    return lines.map { line in
      let name = line.label.replacingOccurrences(of: "Weekly", with: "weekly")
      if let percent = line.percent { return "\(name) \(percent)%" }
      return line.resetPassedTime != nil ? "\(name) reset" : name
    }.joined(separator: ", ")
  }
}

extension UsageGauge {
  /// A window's name as short as the status line wants it: `5h`, `wk`, `wk Opus`, `wk Sonnet`;
  /// takes the provider's name (`five_hour`); any other as `label(_:)`.
  public static func shortLabel(_ name: String) -> String { shortLabel(readable: label(name)) }

  /// `shortLabel(_:)` of a window's readable label (`Line.label`); the raw names live in `label(_:)` alone.
  static func shortLabel(readable: String) -> String {
    switch readable {
    case "5-hour": "5h"
    case "Weekly": "wk"
    case "Weekly Opus": "wk Opus"
    case "Weekly Sonnet": "wk Sonnet"
    default: readable
    }
  }

  /// The windows nearest their cap first, at most `count`: by level, worst first, then by share
  /// used, highest first; a window with no share sorts last among equals.
  public func compact(_ count: Int) -> [Line] {
    let ranked = lines.enumerated().sorted { a, b in
      if a.element.level != b.element.level { return a.element.level > b.element.level }
      switch (a.element.percent, b.element.percent) {
      case (let x?, let y?) where x != y: return x > y
      case (.some, nil): return true
      case (nil, .some): return false
      default: return a.offset < b.offset
      }
    }
    return ranked.prefix(max(count, 0)).map(\.element)
  }
}

extension UsageGauge.Line {
  /// The status line's text for the window: `wk 61%`, `5h reset` (reset since the figures came),
  /// or `5h` when the share is unknown.
  public var compactText: String {
    let name = UsageGauge.shortLabel(readable: label)
    if let percent { return "\(name) \(percent)%" }
    return resetPassedTime != nil ? "\(name) reset" : name
  }
}
