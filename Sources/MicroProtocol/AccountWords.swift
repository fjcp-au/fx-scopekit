import Foundation
import MacsSharedCore

// The words of an account's windows (fx-microprotocol's `docs/emergency-provider.md`, "The
// accounts' figures"; arch's `docs/2026-11-28-accounts-and-limits-design.md`): one set for
// FXMacroscope and FXIsoscope, built from `MicaUsageLimits` windows, as `UsageGauge` words
// the gauge's lines. The times carry their offset (`15:10+08:00`), so a figure read on a
// phone and on a laptop says the same moment.

extension UsageGauge {
  /// One window of an account as its row says it.
  public struct AccountWindowRow: Equatable, Sendable {
    /// The window's name, readable (`5-hour`, `Weekly`).
    public var label: String
    /// `limited until 15:10+08:00`, `24% · resets 23:40+08:00` or `free since 15:10+08:00`;
    /// what is known, never more (a window with no figures says nothing).
    public var words: String
    /// It is used up now, and not yet reset.
    public var isLimited: Bool
    /// Its reset has passed: the window has started afresh.
    public var isFree: Bool
    public var level: Level

    public init(label: String, words: String, isLimited: Bool, isFree: Bool, level: Level) {
      self.label = label
      self.words = words
      self.isLimited = isLimited
      self.isFree = isFree
      self.level = level
    }

    /// `5-hour: 24% · resets 23:40+08:00`, or the label alone when nothing more is known.
    public var full: String { words.isEmpty ? label : "\(label): \(words)" }
  }

  /// The row of one window at `now`. A window is never dropped once it has reset: it reads
  /// `free since` its reset. A `rejected` status before the reset is `limited until` it: the
  /// window's own, or, when it has none, the overall one naming this window as the limiting one
  /// (`overall`).
  public static func accountRow(
    _ window: MicaUsageLimits.Window, overall: MicaUsageLimits? = nil, now: Date = Date(),
    timeZone: TimeZone = .current
  ) -> AccountWindowRow {
    let title = Self.label(window.name)
    let share = window.utilization.map { Int(($0 * 100).rounded()) }
    if let resetsAt = window.resetsAt, resetsAt <= now {
      return AccountWindowRow(
        label: title, words: "free since " + offsetTime(resetsAt, now: now, timeZone: timeZone),
        isLimited: false, isFree: true, level: .normal)
    }
    // A window's own `status` is optional: a rejection may come only as the overall `status`
    // with `limiting_window` (what the CLI's `rate_limit_event` gives).
    let rejected =
      window.status == "rejected"
      || (window.status == nil && overall?.status == "rejected"
        && overall?.limitingWindow == window.name)
    let shownLevel = Self.level(
      status: rejected ? "rejected" : window.status, share: window.utilization)
    if rejected {
      let until = window.resetsAt.map { " until " + offsetTime($0, now: now, timeZone: timeZone) }
      return AccountWindowRow(
        label: title, words: "limited" + (until ?? ""), isLimited: true, isFree: false,
        level: .error)
    }
    let parts = [
      share.map { "\($0)%" },
      window.resetsAt.map { "resets " + offsetTime($0, now: now, timeZone: timeZone) },
    ].compactMap { $0 }
    return AccountWindowRow(
      label: title, words: parts.joined(separator: " · "), isLimited: false, isFree: false,
      level: shownLevel)
  }

  /// The rows of an account's windows, in the provider's order. An account with no 5-hour
  /// window (`default`) has its weekly row alone: nothing is made up for the missing one.
  public static func accountRows(
    _ limits: MicaUsageLimits, now: Date = Date(), timeZone: TimeZone = .current
  ) -> [AccountWindowRow] {
    limits.windows.map { accountRow($0, overall: limits, now: now, timeZone: timeZone) }
  }

  /// `date` as a clock time with its offset (`15:10+08:00`), and its day (`Mon 30 Nov
  /// 11:00+08:00`) when it isn't `now`'s day in `timeZone`.
  public static func offsetTime(_ date: Date, now: Date, timeZone: TimeZone = .current) -> String {
    LimitStatus.timeText(date, now: now, timeZone: timeZone) + offsetText(timeZone, at: date)
  }

  /// The offset of `timeZone` at `date`: `+08:00`, `-03:30`, `+00:00`.
  public static func offsetText(_ timeZone: TimeZone, at date: Date) -> String {
    let seconds = timeZone.secondsFromGMT(for: date)
    let minutes = abs(seconds) / 60
    return (seconds < 0 ? "-" : "+")
      + String(format: "%02d:%02d", minutes / 60, minutes % 60)
  }
}
