import Foundation
import MacsSharedCore

/// The Pacer row and its pane (arch's `docs/2026-11-29-pacer-entity-design.md`, "The Pacer pane"):
/// the pacer as one entity of the macrospace, in words, so FXMacroscope and FXIsoscope draw one
/// thing. Pure: it takes the last `pacing` event, the usage figures, the accounts' figures and the
/// agents held for pace, and gives the row's text, the headline, the give-way note and the
/// sections. An absent event means no figures yet, so it is
/// never shown as "Stopped".
///
/// - the row: `Pacer · On course · 4/6`, `Pacer · —` (greyed), `Pacer · Off`
/// - the headline: `Stopped: Weekly reserve reached (90%), until Tue 09:20 MEL`
/// - the give-way note: `Maximum gives way: 5-hour limit reached, 1 slot on today's credit, until
///   09:20 MEL`, with `(override, you)` after the policy's name while an override stands
public struct PacerPane: Equatable, Sendable {
  /// The row's title.
  public static let title = "Pacer"
  /// A figure the pacer doesn't have.
  public static let none = "\u{2014}"

  /// What the pane has to show.
  public enum State: Equatable, Sendable {
    /// Before its first `pacing` event.
    case noFigures
    case live
  }

  /// A section of the pane, top to bottom after the headline and the policy.
  public enum Section: Equatable, Sendable {
    case slots, windows, reserve, accounts

    /// The section's heading (title style).
    public var title: String {
      switch self {
      case .slots: "Slots"
      case .windows: "Windows"
      case .reserve: "Reserve"
      case .accounts: "Accounts"
      }
    }
  }

  /// A label and its value, in a section's list.
  public struct Row: Equatable, Sendable {
    public var label: String
    public var value: String
  }

  /// One window's row of the Windows table; a figure the pacer lacks reads `PacerPane.none`.
  public struct WindowRow: Equatable, Sendable {
    /// The window as the wire names it (`five_hour`).
    public var name: String
    /// Readable (`5-hour`, `Weekly`).
    public var label: String
    /// The share used, from the usage figures: `62%`.
    public var used: String
    /// The share to end the window at: `90%`.
    public var target: String
    /// The share expected at the reset at the present rate: `87%`.
    public var projected: String
    /// When it resets: `11:00 MEL`, `Tue 09:20 MEL`.
    public var resets: String
    /// The slots this window alone allows.
    public var slots: String
    /// Why it gives them (`Reserve reached`).
    public var reason: String
    /// This window sets the slots now: mark it.
    public var isLimiting: Bool
  }

  /// One account of the Accounts section.
  public struct AccountRow: Equatable, Sendable {
    /// The stored name: what a request carries.
    public var name: String
    /// The name to show (`default` reads `anthropic1`).
    public var shown: String
    /// The account the pacer reads: tick it.
    public var isActive: Bool
    /// Each window's words, as the gauge says them (`5-hour: 24% · resets 23:40+08:00`).
    public var windows: [UsageGauge.AccountWindowRow]
    /// How old its figures are: `9 h old`; nil when none was seen.
    public var age: String?
    /// `Weekly only` for an account with no 5-hour window (`default`), `No figures` when none
    /// was seen, else nil.
    public var note: String?
  }

  public var state: State

  // MARK: The row

  /// The row's words after its title: `On course · 4/6`, `—`, `Off`, `needs a newer
  /// fx-macroharness`.
  public var rowDetail: String
  /// The whole row: `Pacer · On course · 4/6`.
  public var rowText: String { "\(Self.title) · \(rowDetail)" }
  /// Grey the row: no figures, or no pacer to give them.
  public var isGreyed: Bool
  /// New turns are held: the row is orange.
  public var isStopped: Bool
  /// The row's context menu items are enabled: there is a pacer to ask.
  public var menuEnabled: Bool

  // MARK: The pane

  /// The pane's only text while there is nothing to show (`state` isn't `live`).
  public var emptyText: String?
  /// One sentence: the speed, the reason and, for a stop, until when.
  public var headline: String?
  /// Shown above the headline when the policy in force gave way to a window.
  public var giveWayNote: String?
  /// The pacer's latest account switch, worded for the reason line: `On anthropic2: anthropic
  /// spent`. Nil when there is none to show.
  public var switchNote: String?
  /// The override standing: `Override: Maximum, you, until 11:20 MEL, 1 h 20 min left`.
  public var overrideNote: String?
  /// The policies, the override's lengths and Back to Policy.
  public var menu: PaceMenu
  public var slotRows: [Row]
  /// The agents held for pace, each a link to its row: as the app passed them.
  public var heldAgents: [String]
  public var windowRows: [WindowRow]
  public var reserveRows: [Row]
  public var accountRows: [AccountRow]

  /// The sections that have something to show, in the pane's order.
  public var sections: [Section] {
    var shown: [Section] = []
    if !slotRows.isEmpty || !heldAgents.isEmpty { shown.append(.slots) }
    if !windowRows.isEmpty { shown.append(.windows) }
    if !reserveRows.isEmpty { shown.append(.reserve) }
    if !accountRows.isEmpty { shown.append(.accounts) }
    return shown
  }

  /// The pane for the last `pacing` event (nil before the first). `limits` is the usage figures (the share a window has used),
  /// `accounts` the `claude-accounts` line, `currency` the `usage-spend` currency the credit
  /// figures are in (with its `exponent`, 2 for most), and `held` the names of the agents whose summary says `held: "pace"`.
  public init(
    _ pacing: Pacing?, limits: MicaUsageLimits? = nil,
    accounts: ClaudeAccounts? = nil, currency: String? = nil, exponent: Int = 2,
    held: [String] = [], now: Date = Date(), timeZone: TimeZone = .current
  ) {
    menu = PaceMenu(pacing)
    heldAgents = []
    slotRows = []
    windowRows = []
    reserveRows = []
    accountRows = []
    guard let pacing else {
      state = .noFigures
      rowDetail = Self.none
      isGreyed = true
      isStopped = false
      menuEnabled = false
      emptyText = "No figures yet"
      return
    }
    state = .live
    menuEnabled = true
    isStopped = pacing.speed == .stopped
    let words = Words(pacing, limits: limits, now: now, timeZone: timeZone)
    // A stop wins over Off: a window that is out holds the agents whatever the policy.
    let off = (pacing.override?.policy ?? pacing.policy) == .off && pacing.speed != .stopped
    if off {
      rowDetail = "Off"
      isGreyed = false
    } else if let detail = words.rowDetail {
      rowDetail = detail
      isGreyed = false
    } else {
      rowDetail = Self.none
      isGreyed = true
    }
    emptyText = nil
    headline = words.headline
    giveWayNote = words.giveWayNote
    overrideNote = words.overrideNote
    switchNote = pacing.accountSwitch.map(Self.switchWords)
    slotRows = words.slotRows
    heldAgents = held
    windowRows = words.windowRows
    reserveRows = words.reserveRows(currency: currency, exponent: exponent)
    accountRows = (accounts?.accounts ?? []).map {
      Self.accountRow($0, now: now, timeZone: timeZone)
    }
  }

  // MARK: Accounts

  /// The switch in a line: the account's shown name (`default` reads `anthropic1`), and a bare
  /// `Switched account` for a reason this build doesn't know or a name the wire left out.
  static func switchWords(_ change: PaceAccountSwitch) -> String {
    let from = change.from.map(ClaudeAccountName.shown)
    let to = change.to.map(ClaudeAccountName.shown)
    switch change.why {
    case .spent:
      guard let to else { break }
      return from.map { "On \(to): \($0) spent" } ?? "On \(to): the previous account spent"
    case .lifted:
      guard let to else { break }
      return "Back on \(to): its limit lifted"
    case .failed:
      let tried = to.map { "Couldn't switch to \($0)" } ?? "Couldn't switch account"
      return from.map { tried + ", still on \($0)" } ?? tried
    case .allSpent:
      return "Every account is spent"
    case .pinned:
      guard let to else { break }
      return "On \(to): your choice"
    case .unknown:
      break
    }
    return to.map { "On \($0)" } ?? "Switched account"
  }

  private static func accountRow(
    _ account: ClaudeAccounts.Account, now: Date, timeZone: TimeZone
  ) -> AccountRow {
    let rows = account.rows(now: now, timeZone: timeZone)
    let names = account.usage?.windows.map(\.name) ?? []
    let note: String? =
      if account.usage == nil {
        "No figures"
      } else if !names.contains("five_hour"), names.contains("seven_day") {
        "Weekly only"
      } else {
        nil
      }
    return AccountRow(
      name: account.name, shown: account.shown, isActive: account.active, windows: rows,
      age: account.usage.map { age(of: $0.observedAt, now: now) }, note: note)
  }

  /// How old a figure is: `just now`, `12 min old`, `9 h old`, `3 d old`.
  public static func age(of date: Date, now: Date) -> String {
    let seconds = now.timeIntervalSince(date)
    if seconds < 60 { return "just now" }
    let minutes = Int(seconds / 60)
    if minutes < 60 { return "\(minutes) min old" }
    if minutes < 1_440 { return "\(minutes / 60) h old" }
    return "\(minutes / 1_440) d old"
  }

  /// A span still to run: `ending now`, `12 min`, `1 h 20 min`, `2 d 3 h`.
  public static func timeLeft(_ seconds: TimeInterval) -> String {
    let minutes = Int((seconds / 60).rounded(.up))
    if minutes <= 0 { return "ending now" }
    if minutes < 60 { return "\(minutes) min" }
    if minutes < 1_440 {
      let rest = minutes % 60
      return rest == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(rest) min"
    }
    let hours = (minutes % 1_440) / 60
    return hours == 0 ? "\(minutes / 1_440) d" : "\(minutes / 1_440) d \(hours) h"
  }

  // MARK: The words of one state

  /// The words worked out from one `pacing` event.
  private struct Words {
    let pacing: Pacing
    let limits: MicaUsageLimits?
    let now: Date
    let timeZone: TimeZone

    init(_ pacing: Pacing, limits: MicaUsageLimits?, now: Date, timeZone: TimeZone) {
      self.pacing = pacing
      self.limits = limits
      self.now = now
      self.timeZone = timeZone
    }

    func time(_ date: Date) -> String { UsageGauge.time(date, now: now, timeZone: timeZone) }

    /// The policy in force: the override's while one stands.
    var policy: PacePolicy? { pacing.override?.policy ?? pacing.policy }

    var speedWord: String? {
      guard let speed = pacing.speed else { return nil }
      switch speed {
      case .onCourse: return "On course"
      case .slowing: return "Slowing"
      case .stopped: return "Stopped"
      case .maximum: return "Maximum"
      case .economy: return "Economy"
      case .other: return nil
      }
    }

    private func slotsText(_ count: Int) -> String { count == 1 ? "1 slot" : "\(count) slots" }

    /// `On course · 4/6`; a stop is the word alone; nil for no speed this build knows.
    var rowDetail: String? {
      guard let word = speedWord else { return nil }
      if pacing.speed == .stopped { return word }
      guard pacing.slots > 0 else { return word }
      guard let inUse = pacing.inUse else { return "\(word) · \(slotsText(pacing.slots))" }
      return "\(word) · \(inUse)/\(pacing.slots)"
    }

    /// When the limiting window resets, if that is still ahead.
    var limitingReset: Date? {
      guard let name = pacing.limitingWindow else { return nil }
      let own = pacing.window(named: name)?.resetsAt
      let used = limits?.windows.first(where: { $0.name == name })?.resetsAt
      return (own ?? used).flatMap { $0 > now ? $0 : nil }
    }

    private func percent(_ share: Double) -> Int { Int((share * 100).rounded()) }

    /// What the reason says, in a sentence's middle: `Weekly reserve reached (90%)`.
    /// `untilFollows`: the sentence goes on to say when the stop ends, so a window's phrase
    /// leaves its reset time out.
    func reasonPhrase(untilFollows: Bool) -> String? {
      let window = pacing.limiting
      let label = pacing.limitingWindow.map(UsageGauge.label)
      switch pacing.reason {
      case .window?: return windowPhrase(window, naming: !(untilFollows && limitingReset != nil))
      case .reserve?:
        let share = window?.target.map { " (\(percent($0))%)" } ?? ""
        return (label.map { "\($0) reserve" } ?? "Reserve") + " reached" + share
      case .credit?:
        let head = label.map { "\($0) limit reached" } ?? "Limit reached"
        return pacing.slots > 0
          ? "\(head), \(slotsText(pacing.slots)) on today's credit" : "\(head), no credit today"
      case .policy?: return policy == .off ? "pacer off" : "by policy"
      case .override?: return "by override"
      case .learning?: return "learning the rate"
      case .api?: return "no usage figures"
      case .other?, nil: return nil
      }
    }

    /// `5-hour 62%, about 90% by 11:20 MEL`, `Weekly 84%, 2 days left`, or `5-hour 62%, resets
    /// 11:20 MEL` when no projection is known.
    private func windowPhrase(_ window: PaceWindow?, naming: Bool) -> String? {
      guard let window else { return nil }
      let usage = limits?.windows.first { $0.name == window.name }
      let reset = window.resetsAt ?? usage?.resetsAt
      let past = reset.map { $0 <= now } ?? false
      var head = UsageGauge.label(window.name)
      if !past, let used = usage?.utilization { head += " \(percent(used))%" }
      guard naming, let reset, !past else { return head }
      let left = reset.timeIntervalSince(now)
      if left >= 86_400 {
        let days = Int(left / 86_400)
        return head + ", \(days) \(days == 1 ? "day" : "days") left"
      }
      if let projected = window.projected {
        return head + ", about \(percent(projected))% by \(time(reset))"
      }
      return head + ", resets \(time(reset))"
    }

    var headline: String? {
      guard let word = speedWord else { return nil }
      var parts = word
      let stopped = pacing.speed == .stopped
      if let reason = reasonPhrase(untilFollows: stopped) { parts += ": " + reason }
      if stopped, let reset = limitingReset { parts += ", until " + time(reset) }
      return parts
    }

    /// The policy in force is Maximum or Economy and the speed isn't its word: a window gave way.
    var giveWayNote: String? {
      guard let choice = policy?.choice, let speed = pacing.speed, speed.isKnown else { return nil }
      let own: PaceSpeed
      switch choice {
      case .maximum: own = .maximum
      case .economy: own = .economy
      case .finish, .off: return nil
      }
      guard speed != own else { return nil }
      var name = choice.name
      if let override = pacing.override {
        let who = override.by.map { $0 == "felix" ? "you" : $0 }
        name += " (" + (["override"] + (who.map { [$0] } ?? [])).joined(separator: ", ") + ")"
      }
      var note = name + " gives way"
      if let reason = reasonPhrase(untilFollows: true) { note += ": " + reason }
      if let reset = limitingReset { note += ", until " + time(reset) }
      return note
    }

    var overrideNote: String? {
      guard let override = pacing.override else { return nil }
      var parts = [override.policy.choice?.name ?? LabelCase.sentence(override.policy.wire)]
      if let by = override.by { parts.append(by == "felix" ? "you" : by) }
      if let until = override.until {
        parts.append("until " + time(until))
        parts.append(PacerPane.timeLeft(until.timeIntervalSince(now)) + " left")
      }
      return "Override: " + parts.joined(separator: ", ")
    }

    var slotRows: [Row] {
      var rows: [Row] = []
      if pacing.speed != nil || pacing.slots > 0 {
        rows.append(Row(label: "Slots", value: "\(pacing.slots)"))
      }
      if let inUse = pacing.inUse { rows.append(Row(label: "In use", value: "\(inUse)")) }
      if let wanting = pacing.wanting { rows.append(Row(label: "Waiting", value: "\(wanting)")) }
      if let max = pacing.maxSlots { rows.append(Row(label: "Most at once", value: "\(max)")) }
      if let api = pacing.apiSlots { rows.append(Row(label: "API provider", value: "\(api)")) }
      return rows
    }

    var windowRows: [WindowRow] {
      pacing.windows.map { window in
        let usage = limits?.windows.first { $0.name == window.name }
        let reset = window.resetsAt ?? usage?.resetsAt
        let gone = usage?.resetsAt.map { $0 <= now } ?? false
        func share(_ value: Double?) -> String {
          value.map { "\(percent($0))%" } ?? PacerPane.none
        }
        return WindowRow(
          name: window.name, label: UsageGauge.label(window.name),
          used: gone ? PacerPane.none : share(usage?.utilization), target: share(window.target),
          projected: share(window.projected),
          resets: reset.map(time) ?? PacerPane.none,
          slots: window.slots.map(String.init) ?? PacerPane.none,
          reason: window.reason.map(Self.reasonWords) ?? PacerPane.none,
          isLimiting: window.name == pacing.limitingWindow)
      }
    }

    private static func reasonWords(_ reason: PaceReason) -> String {
      switch reason {
      case .window: "Its figures"
      case .reserve: "Reserve reached"
      case .credit: "Limit reached, credit rule"
      case .learning: "Learning the rate"
      default: PacerPane.none
      }
    }

    func reserveRows(currency: String?, exponent: Int) -> [Row] {
      func money(_ amount: Double) -> String {
        guard let currency else { return String(format: "%.2f", amount) }
        let scale = (0..<max(0, min(exponent, 6))).reduce(1.0) { value, _ in value * 10 }
        return Money(
          amountMinor: Int((amount * scale).rounded()), currency: currency,
          exponent: max(0, min(exponent, 6))
        ).display
      }
      var rows: [Row] = []
      if let reserve = pacing.reserve {
        rows.append(Row(label: "Kept back", value: "\(percent(reserve))%"))
      }
      if let credit = pacing.creditPerDay {
        rows.append(Row(label: "Credit per day", value: money(credit)))
      }
      if let spent = pacing.spentToday {
        rows.append(Row(label: "Spent today", value: money(spent)))
      }
      return rows
    }
  }
}
