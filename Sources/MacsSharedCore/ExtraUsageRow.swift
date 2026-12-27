import Foundation

/// The usage gauge's third row, **Extra usage**, under the five-hour and weekly windows
/// (fx-agents-arch `docs/2026-11-27-credit-balance-design.md`, "What the charts show"; backlog
/// item 20261126001215). Pure: the states, the words, the cues and the staleness, from a
/// `UsageSpend`, so the Mac and the phone draw one thing. The headroom is "left" under the cap and
/// the text says "this month", so the cap is never read as credit.
public struct ExtraUsageRow: Equatable, Sendable {
  /// What the row is showing.
  public enum State: Equatable, Sendable {
    /// A provider without account figures: no row, as the windows are hidden.
    case hidden
    /// No figures yet (the claude core, or a harness that doesn't forward them).
    case noFigures
    /// Extra usage is off for the account.
    case off
    /// On, with a cap.
    case capped
    /// On, with no cap.
    case noCap
    /// The spend is at the cap.
    case capReached
    /// A cap is set but can't be read: "capped, amount unknown".
    case capUnreadable
  }

  /// How the row's text and bar are tinted. Unknown is grey, never orange.
  public enum Cue: Equatable, Sendable {
    case normal
    /// Under a fifth of the cap left, or the endpoint's severity isn't `normal`.
    case orange
    /// At the cap.
    case red
    /// Unknown, off or stale.
    case grey
  }

  /// The balance line below the row.
  public struct Balance: Equatable, Sendable {
    /// `Balance US$99.32`, or `Balance —` when the endpoint gave none.
    public var text: String
    /// Orange under ten units of its currency; grey for the placeholder.
    public var cue: Cue
    /// The help tag of the placeholder: why there is no balance, and where it is. Nil when the
    /// balance is shown.
    public var help: String?
    /// The link of the placeholder (claude.ai's Settings › Usage); nil when the balance is shown.
    public var link: URL?

    /// Whether this is the placeholder, not a figure.
    public var isPlaceholder: Bool { link != nil }
  }

  public var state: State
  /// The row's words: `US$5.41 of US$20.00 this month · US$14.59 left`, `US$5.41 this month · no
  /// cap`, `US$20.00 of US$20.00 · cap reached`, `Extra usage off`, `Extra usage —`. Empty for
  /// `hidden`. Stale figures carry ` · as of 14:05` after them.
  public var text: String
  /// The bar's fill, 0 to 1: the spend over the cap. Nil when there is no bar (no cap, off, no
  /// figures, an unreadable cap).
  public var bar: Double?
  public var cue: Cue
  /// The balance line; nil for `hidden`.
  public var balance: Balance?
  /// The figures are over an hour old.
  public var isStale: Bool
  /// When the figures are from, as `14:05` in the time zone asked for; set only when stale (and
  /// there are figures).
  public var asOf: String?
  /// The last fetch failed: the row adds "couldn't update".
  public var couldntUpdate: Bool
  /// The help tag for `couldntUpdate`: the failure's words (`unauthorised`, `rate-limited`, ...).
  public var failureHelp: String?

  /// Figures older than this are stale.
  public static let staleAfter: TimeInterval = 3600
  /// The row turns orange when the headroom is under one of this many parts of the cap: a fifth.
  public static let lowShareDivisor = 5
  /// The balance turns orange under this many whole units of its currency.
  public static let lowBalanceUnits = 10
  /// Where the balance is.
  public static let balanceLink = URL(string: "https://claude.ai/settings/usage")!
  public static let balancePlaceholderHelp =
    "Anthropic doesn't report the balance to the app; it's on claude.ai under Settings › Usage"

  /// The row for `spend` (nil: none yet). `providerReportsFigures` is `provider-changed`'s
  /// `usage_limits`: false hides the row (an API-key provider has no account figures); nil
  /// (the core doesn't say) and true show it. `timeZone` is the one the "as of" time is written
  /// in (Melbourne, as the user reads times).
  public static func make(
    spend: UsageSpend?, providerReportsFigures: Bool? = nil, now: Date = Date(),
    timeZone: TimeZone = TimeZone(identifier: "Australia/Melbourne") ?? .current
  ) -> ExtraUsageRow {
    if providerReportsFigures == false {
      return ExtraUsageRow(
        state: .hidden, text: "", bar: nil, cue: .grey, balance: nil, isStale: false, asOf: nil,
        couldntUpdate: false, failureHelp: nil)
    }
    guard let spend else {
      return ExtraUsageRow(
        state: .noFigures, text: "Extra usage —", bar: nil, cue: .grey, balance: placeholder(),
        isStale: false, asOf: nil, couldntUpdate: false, failureHelp: nil)
    }

    let stale = now.timeIntervalSince(spend.fetchedAt) > staleAfter
    let asOf = stale ? clock(spend.fetchedAt, timeZone) : nil
    let failed = spend.failedAt != nil
    let (state, body, bar, cue) = describe(spend)

    var text = body
    if stale, let asOf { text += " · as of \(asOf)" }
    if failed { text += " · couldn't update" }
    return ExtraUsageRow(
      state: state, text: text, bar: bar, cue: stale ? .grey : cue,
      balance: balance(spend.balance), isStale: stale, asOf: asOf, couldntUpdate: failed,
      failureHelp: failed ? spend.error : nil)
  }

  // MARK: The states

  private static func describe(_ spend: UsageSpend) -> (State, String, Double?, Cue) {
    if spend.enabled == false { return (.off, "Extra usage off", nil, .grey) }
    // The endpoint's word that the cap is reached stands without the spend figure.
    if spend.capReached {
      let text =
        switch (spend.used, spend.limit) {
        case (let used?, let limit?): "\(used.display) of \(limit.display) · cap reached"
        case (let used?, nil): "\(used.display) · cap reached"
        case (nil, let limit?): "Cap of \(limit.display) reached"
        case (nil, nil): "Cap reached"
        }
      return (.capReached, text, 1, .red)
    }
    guard let used = spend.used else {
      // Nothing is known of the spend: never orange, and never zero.
      let text = spend.enabled == true ? "Extra usage on · spend unknown" : "Extra usage —"
      return (.noFigures, text, nil, .grey)
    }
    let severe = spend.severity.map { $0 != "normal" } ?? false

    if spend.capUnreadable {
      return (
        .capUnreadable, "\(used.display) this month · capped, amount unknown", nil,
        severe ? .orange : .normal
      )
    }
    if let limit = spend.limit {
      let share = used.share(of: limit)
      let remaining = limit.minus(used)
      let left = remaining.map { " · \($0.display) left" } ?? ""
      // Under a fifth of the cap left, in whole minor units (no float edge at exactly a fifth).
      let low =
        remaining.map {
          let (scaled, overflow) = $0.amountMinor.multipliedReportingOverflow(by: lowShareDivisor)
          return !overflow && scaled < limit.amountMinor
        } ?? false
      return (
        .capped, "\(used.display) of \(limit.display) this month\(left)",
        share.map { min(max($0, 0), 1) }, low || severe ? .orange : .normal
      )
    }
    // `capped` false, or not known: a cap is never invented.
    let tail = spend.capped == false ? " · no cap" : ""
    return (.noCap, "\(used.display) this month\(tail)", nil, severe ? .orange : .normal)
  }

  private static func balance(_ balance: Money?) -> Balance {
    guard let balance else { return placeholder() }
    let low = balance.isUnder(wholeUnits: lowBalanceUnits) ?? false
    return Balance(text: "Balance \(balance.display)", cue: low ? .orange : .normal, help: nil, link: nil)
  }

  private static func placeholder() -> Balance {
    Balance(text: "Balance —", cue: .grey, help: balancePlaceholderHelp, link: balanceLink)
  }

  private static func clock(_ date: Date, _ timeZone: TimeZone) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = "HH:mm"
    return formatter.string(from: date)
  }
}
