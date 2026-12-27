import Foundation
import MacsSharedCore

/// The Inference row (arch's `docs/2026-11-29-providers-item-design.md`, "scki"): one item at the
/// top of the navigation, in words, so FXMacroscope and FXIsoscope draw one thing. Pure: it takes
/// the accounts' figures, the usage board's newest `claude-subscription` figures and the
/// emergency count, and gives the row's text, its tint and whether to grey it.
///
/// - `Inference · anthropic2 · 5-hour 42%`: the active account and the window that limits it now
/// - `Inference · 3 on fireworks`: while this macrospace has agents on the emergency provider
/// - `Inference`, greyed: no figures yet (an older harness, an API provider)
public struct ProvidersRow: Equatable, Sendable {
  /// The row's title, in the navigation.
  public static let rowTitle = "Inference"
  /// The pane's and the menus' name; the row alone reads `rowTitle`.
  public static let title = "Providers"

  /// How to tint the row: the gauge's rule, and red for the emergency words.
  public enum Tint: Equatable, Sendable {
    case normal, warning
    /// At the cap, or agents on the emergency provider: red.
    case error
  }

  /// The row's words after its row title: `anthropic2 · 5-hour 42%`, `3 on fireworks`; empty for none.
  public var detail: String
  /// The whole row: `Inference · anthropic2 · 5-hour 42%`, or `Inference` alone.
  public var text: String { detail.isEmpty ? Self.rowTitle : "\(Self.rowTitle) · \(detail)" }
  public var tint: Tint
  /// Grey the row: there are no figures to show and no emergency to name.
  public var isGreyed: Bool
  /// Agents of this macrospace are on the emergency provider.
  public var isEmergency: Bool
  /// The limiting window's reset time, when the figures name one (`18:00`).
  public var resetTime: String?

  /// - Parameters:
  ///   - accounts: maha's `claude-accounts` line; nil from an older harness.
  ///   - usage: the usage board's newest `claude-subscription` figures; read when the active
  ///     account has none, or there is no single active account.
  ///   - emergencyCount: this macrospace's agents on the emergency provider.
  ///   - emergencyProvider: that provider's name, for the words; nil reads `emergency provider`.
  public init(
    accounts: ClaudeAccounts?, usage: MicaUsageLimits?, emergencyCount: Int = 0,
    emergencyProvider: String? = nil, now: Date = Date(), timeZone: TimeZone = .current
  ) {
    if emergencyCount > 0 {
      let name = UntrustedText.display(emergencyProvider).flatMap { $0.isEmpty ? nil : $0 }
      detail = "\(emergencyCount) on \(name ?? "emergency provider")"
      tint = .error
      isGreyed = false
      isEmergency = true
      resetTime = nil
      return
    }
    let active = accounts?.active
    let figures = active?.usage ?? usage
    var parts: [String] = []
    if let name = active?.name { parts.append(name) }
    var level = UsageGauge.Level.normal
    var hasLine = false
    var reset: String?
    if let figures {
      let gauge = UsageGauge(figures, now: now, timeZone: timeZone)
      if let line = Self.limiting(gauge) {
        parts.append(line.short)
        hasLine = true
        reset = line.resetTime
      }
      level = gauge.level
    }
    detail = parts.joined(separator: " · ")
    tint =
      switch level {
      case .normal: .normal
      case .warning: .warning
      case .error: .error
      }
    isGreyed = !hasLine
    isEmergency = false
    resetTime = reset
  }

  /// The row's state (navigation states design): Off with no figures, Waiting on you while
  /// agents use the emergency provider, otherwise Resting, with the words for the cap.
  public var navState: NavState {
    if isEmergency { return NavState("Emergency in use", .waitingOnYou) }
    if isGreyed { return NavState("No figures", .off) }
    switch tint {
    case .error:
      return NavState(
        "On", .resting, words: resetTime.map { "At the cap till \($0)" } ?? "At the cap")
    case .warning: return NavState("On", .resting, words: "Near the cap")
    case .normal: return NavState("On", .resting, words: "Normal")
    }
  }

  /// The window that limits now when the figures name one, otherwise the one with the highest
  /// share used (a window that has reset has no share); nil without windows.
  static func limiting(_ gauge: UsageGauge) -> UsageGauge.Line? {
    if let named = gauge.lines.first(where: \.isLimiting) { return named }
    return gauge.lines.max { ($0.percent ?? -1) < ($1.percent ?? -1) }
  }
}
