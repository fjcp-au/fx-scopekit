import Foundation

// A usage limit as a row shows it (fx-microprotocol 6.6.0, `docs/limits.md`; arch's
// `docs/2026-11-26-limits-and-cold-resume-design.md`, Part 6): one type and one set of words
// for the wire's `limit` event (MicroProtocol's `MicaLimit`) and for the summary's `limit`
// object (MacroHarness's `HarnessSessionSummary.limit`), so FXMacroscope and FXIsoscope say the same.

/// Why an agent is stopped by a limit. An open enum: a kind this build doesn't know reads as
/// `other`.
public enum LimitKind: String, Equatable, Hashable, Sendable {
  /// A usage window (the five-hour or the seven-day) is used up; it lifts at `resets_at`.
  case window
  /// The account is out of credit: no reset, a top-up lifts it.
  case credit
  /// A spending cap is reached; a reset only if the provider's text gave one.
  case cap
  /// A kind this build doesn't know.
  case other

  public init(wire: String?) { self = wire.flatMap(Self.init(rawValue:)) ?? .other }
}

/// What a row needs to say an agent is limited: the kind, when it lifts, and whether a top-up
/// lifts it sooner.
public struct LimitStatus: Equatable, Hashable, Sendable {
  public var kind: LimitKind
  /// When it lifts; nil for credit, and for a cap whose text gave none.
  public var resetsAt: Date?
  /// The human can lift it sooner by topping up (the wire sends it only when true).
  public var topup: Bool
  /// The limit is on the emergency provider (fx-microprotocol's `emergency-provider.md`; the
  /// wire sends it only when true): a credit-out there is `credit` with this set.
  public var emergency: Bool
  /// The Claude account the limit was hit on (mitp 6.22.0, a `claude_accounts` name; nil when
  /// unknown). Shown to the user, so decode it through `UntrustedText.display`.
  public var account: String?

  public init(
    kind: LimitKind, resetsAt: Date? = nil, topup: Bool = false, emergency: Bool = false,
    account: String? = nil
  ) {
    self.account = account
    self.kind = kind
    self.resetsAt = resetsAt
    self.topup = topup
    self.emergency = emergency
  }

  /// The SF Symbol of a limited row: an hourglass, for every kind (one look, not one per kind).
  public static let symbol = "hourglass"

  /// The row's words: `Limited · until 18:20` (the clock in `timeZone`, with the day when it
  /// isn't `now`'s: `Limited · until Mon 30 Nov 11:00`); `Limited · out of credit`;
  /// `Limited · at its spending cap`; plain `Limited` when nothing more is known. A credit-out on
  /// the emergency provider says so: `Limited · emergency provider out of credit`.
  /// With an `account` the name follows the kind in brackets: `Limited (anthropic2) · until 18:20`.
  /// The name is the one shown (`ClaudeAccountName.shown`): the base account's stored name `default` reads
  /// `anthropic1`.
  public func words(now: Date = Date(), timeZone: TimeZone = .current) -> String {
    let limited =
      account.map { $0.isEmpty ? "Limited" : "Limited (\(ClaudeAccountName.shown($0)))" } ?? "Limited"
    if let resetsAt {
      return limited + " · until " + Self.timeText(resetsAt, now: now, timeZone: timeZone)
    }
    switch kind {
    case .credit:
      return limited + (emergency ? " · emergency provider out of credit" : " · out of credit")
    case .cap: return limited + " · at its spending cap"
    case .window, .other: return limited
    }
  }

  /// `date` as a clock time (`18:20`), or with its day (`Mon 30 Nov 11:00`) when it isn't
  /// `now`'s day in `timeZone`.
  public static func timeText(_ date: Date, now: Date, timeZone: TimeZone) -> String {
    let sameDay = DateTextCache.calendar(in: timeZone).isDate(date, inSameDayAs: now)
    return DateTextCache.string(date, pattern: sameDay ? "HH:mm" : "EEE d MMM HH:mm", in: timeZone)
  }
}
