import Foundation
import MacsSharedCore

/// The account's usage limits, from a `usage-limits` event (fx-microprotocol 1.79.0,
/// `docs/usage-limits.md`): for Claude, the five-hour and seven-day windows of the
/// subscription. Account-wide, so every session on the account reports the same
/// figures, and a client showing several shows the newest by `observedAt` for each
/// `source` (`newest(_:)`). Open-ended strings (`source`, window names, statuses) pass
/// through as the provider gave them; every field but `source` and `observedAt` is
/// optional. State, not conversation: never part of the transcript's entries.
public struct MicaUsageLimits: Equatable, Sendable {
  /// What the figures describe: `claude-subscription`; others may come.
  public var source: String
  /// When the sender saw them.
  public var observedAt: Date
  /// The overall status: `allowed`, `allowed_warning`, `rejected`, ...
  public var status: String?
  /// When the limiting window resets.
  public var resetsAt: Date?
  /// The name of the window that limits now.
  public var limitingWindow: String?
  /// Each window, in the provider's order.
  public var windows: [Window]
  public var overage: Overage?

  public static let claudeSubscription = "claude-subscription"

  public struct Window: Equatable, Sendable {
    /// `five_hour`, `seven_day`, ...
    public var name: String
    /// The share used, 0 to 1.
    public var utilization: Double?
    public var resetsAt: Date?
    public var status: String?

    /// The window's length, from its name: `five_hour` is 5 hours; `seven_day` and any
    /// `seven_day_*` are 7 days; any other name, nil.
    public var length: TimeInterval? { Self.length(ofWindowNamed: name) }

    public static func length(ofWindowNamed name: String) -> TimeInterval? {
      if name == "five_hour" { return 5 * 3600 }
      if name == "seven_day" || name.hasPrefix("seven_day_") { return 7 * 86400 }
      return nil
    }

    /// How far through its time the window is at `now`, 0 to 1: `1 - (resetsAt - now) /
    /// length`, clamped. Nil when the length is unknown, `resetsAt` is missing, or the
    /// reset has passed.
    public func timeGone(now: Date = Date()) -> Double? {
      guard let length, let resetsAt, resetsAt > now else { return nil }
      return min(max(1 - resetsAt.timeIntervalSince(now) / length, 0), 1)
    }

    public init(name: String, utilization: Double? = nil, resetsAt: Date? = nil, status: String? = nil) {
      self.name = name
      self.utilization = utilization
      self.resetsAt = resetsAt
      self.status = status
    }
  }

  public struct Overage: Equatable, Sendable {
    public var status: String?
    public var inUse: Bool?
    public var resetsAt: Date?

    public init(status: String? = nil, inUse: Bool? = nil, resetsAt: Date? = nil) {
      self.status = status
      self.inUse = inUse
      self.resetsAt = resetsAt
    }
  }

  public init(
    source: String, observedAt: Date, status: String? = nil, resetsAt: Date? = nil,
    limitingWindow: String? = nil, windows: [Window] = [], overage: Overage? = nil
  ) {
    self.source = source
    self.observedAt = observedAt
    self.status = status
    self.resetsAt = resetsAt
    self.limitingWindow = limitingWindow
    self.windows = windows
    self.overage = overage
  }

  /// The event's fields; nil without a string `source` and a numeric `observed_at`. A
  /// window without a name is skipped; a field of the wrong type is absent.
  public init?(object: [String: Any]) {
    guard let source = object["source"] as? String,
      let observed = Self.seconds(object["observed_at"])
    else { return nil }
    self.source = source
    observedAt = observed
    status = object["status"] as? String
    resetsAt = Self.seconds(object["resets_at"])
    limitingWindow = object["limiting_window"] as? String
    windows = ((object["windows"] as? [Any]) ?? []).compactMap { item in
      guard let window = item as? [String: Any], let name = window["name"] as? String else {
        return nil
      }
      return Window(
        name: name, utilization: Self.number(window["utilization"]),
        resetsAt: Self.seconds(window["resets_at"]), status: window["status"] as? String)
    }
    overage = (object["overage"] as? [String: Any]).map { o in
      Overage(
        status: o["status"] as? String, inUse: Self.bool(o["in_use"]),
        resetsAt: Self.seconds(o["resets_at"]))
    }
  }

  /// The newest figures of each source, by `observedAt` (the first of equals kept),
  /// in the order each source first appears.
  public static func newest(_ all: some Sequence<MicaUsageLimits>) -> [MicaUsageLimits] {
    var order: [String] = []
    var best: [String: MicaUsageLimits] = [:]
    for limits in all {
      if let held = best[limits.source] {
        if limits.observedAt > held.observedAt { best[limits.source] = limits }
      } else {
        order.append(limits.source)
        best[limits.source] = limits
      }
    }
    return order.compactMap { best[$0] }
  }

  /// Whether these figures replace `held`: there is none, it's another source's, or this
  /// has the greater `observedAt`; a tie goes to the later arrival, this one
  /// (fx-microprotocol 1.109.0, `UsageLimits::supersedes`). An older set from a slower
  /// session never replaces a newer one.
  public func supersedes(_ held: MicaUsageLimits?) -> Bool {
    guard let held, held.source == source else { return true }
    return observedAt >= held.observedAt
  }

  /// `limits` when it supersedes `held`, else `held`: what a transcript, or a board of
  /// several, keeps.
  public static func keeping(_ limits: MicaUsageLimits, over held: MicaUsageLimits?) -> MicaUsageLimits {
    guard let held, !limits.supersedes(held) else { return limits }
    return held
  }

  private static func number(_ value: Any?) -> Double? {
    guard let n = value as? NSNumber, !n.isBoolean else { return nil }
    return n.doubleValue
  }

  private static func seconds(_ value: Any?) -> Date? {
    number(value).map { Date(timeIntervalSince1970: $0) }
  }

  private static func bool(_ value: Any?) -> Bool? {
    guard let n = value as? NSNumber, n.isBoolean else { return nil }
    return n.boolValue
  }
}

/// The usage limits as a quiet gauge draws them: one line per window, each with its
/// percentage used and when it resets, in the device's time zone, and how close to its
/// cap it is. Shared with fx-isoscope, which draws the same gauge.
public struct UsageGauge: Equatable, Sendable {
  public enum Level: Int, Comparable, Sendable {
    case normal
    /// Nearing the cap: `allowed_warning`, or `warningShare` used or more.
    case warning
    /// At the cap: `rejected`.
    case error

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
  }

  public struct Line: Equatable, Sendable {
    /// The window's name, readable: `5-hour`, `Weekly`, or the name with spaces.
    public var label: String
    /// Whole percent used, nil when unknown (or the window has reset since).
    public var percent: Int?
    /// When it resets (`Resets 14:00 MEL`, `Resets Fri 13:00 MEL`), or that it has
    /// since; nil when unknown.
    public var resets: String?
    /// The reset time alone (`14:00 MEL`, `Fri 13:00 MEL`), for a narrow row; nil when
    /// unknown or already past.
    public var resetTime: String?
    /// The time alone (`14:00 MEL`) of a reset that has passed (the window has started
    /// afresh), for a narrow row: apps read this, never the text of `resets`; nil when the
    /// reset is unknown or still to come.
    public var resetPassedTime: String?
    public var level: Level
    /// It is the window that limits now.
    public var isLimiting: Bool
    /// How far through its time the window is (0 to 1), to draw beside `percent`; nil when
    /// unknown or the window has reset.
    public var timeGone: Double?

    public init(
      label: String, percent: Int?, resets: String?, resetTime: String? = nil, level: Level,
      isLimiting: Bool = false, timeGone: Double? = nil, resetPassedTime: String? = nil
    ) {
      self.timeGone = timeGone
      self.resetPassedTime = resetPassedTime
      self.label = label
      self.percent = percent
      self.resets = resets
      self.resetTime = resetTime
      self.level = level
      self.isLimiting = isLimiting
    }

    /// `5-hour 24%`, `Weekly 91%`, `5-hour` when the share is unknown.
    public var short: String { percent.map { "\(label) \($0)%" } ?? label }
    /// `5-hour 24% · Resets 14:00 MEL`.
    public var full: String { [short, resets].compactMap { $0 }.joined(separator: " · ") }
  }

  public var lines: [Line]
  /// The overall level: the worst of the lines and the overall status.
  public var level: Level
  /// `Overage in use`, only while it is.
  public var overage: String?

  /// The share used from which a window reads as nearing its cap.
  public static let warningShare = 0.8

  public init(_ limits: MicaUsageLimits, now: Date = Date(), timeZone: TimeZone = .current) {
    var lines: [Line] = limits.windows.map { window in
      let past = window.resetsAt.map { $0 <= now } ?? false
      let level =
        past ? Level.normal : Self.level(status: window.status, share: window.utilization)
      return Line(
        label: Self.label(window.name),
        percent: past ? nil : window.utilization.map { Int(($0 * 100).rounded()) },
        resets: window.resetsAt.map { Self.resets($0, now: now, timeZone: timeZone) },
        resetTime: past ? nil : window.resetsAt.map { Self.time($0, now: now, timeZone: timeZone) },
        level: level, isLimiting: window.name == limits.limitingWindow,
        timeGone: window.timeGone(now: now),
        resetPassedTime: past
          ? window.resetsAt.map { Self.time($0, now: now, timeZone: timeZone) } : nil)
    }
    // No windows (`unifiedWindows` is undocumented): the top-level figures alone.
    if lines.isEmpty, let name = limits.limitingWindow ?? limits.resetsAt.map({ _ in "" }) {
      let past = limits.resetsAt.map { $0 <= now } ?? false
      lines.append(
        Line(
          label: name.isEmpty ? "Limit" : Self.label(name), percent: nil,
          resets: limits.resetsAt.map { Self.resets($0, now: now, timeZone: timeZone) },
          resetTime: past ? nil : limits.resetsAt.map { Self.time($0, now: now, timeZone: timeZone) },
          level: past ? .normal : Self.level(status: limits.status, share: nil), isLimiting: true,
          resetPassedTime: past
            ? limits.resetsAt.map { Self.time($0, now: now, timeZone: timeZone) } : nil))
    }
    self.lines = lines
    let overall = Self.level(status: limits.status, share: nil)
    level = max(overall, lines.map(\.level).max() ?? .normal)
    overage = limits.overage?.inUse == true ? "Overage in use" : nil
  }

  /// A status and a share used as a level: `rejected` is the cap, `allowed_warning` or
  /// `warningShare` and over nears it; anything else, unknown statuses included, is
  /// normal.
  public static func level(status: String?, share: Double?) -> Level {
    if status == "rejected" { return .error }
    if status == "allowed_warning" || (share ?? 0) >= warningShare { return .warning }
    return .normal
  }

  /// `Resets 14:00 MEL`, or `Reset since 14:00 MEL` once the time has passed (the
  /// figures predate it: the window has started afresh).
  public static func resets(_ date: Date, now: Date, timeZone: TimeZone = .current) -> String {
    date <= now
      ? "Reset since \(time(date, now: now, timeZone: timeZone))"
      : "Resets \(time(date, now: now, timeZone: timeZone))"
  }

  /// A window's name, readable; an unknown one with its first word capitalised
  /// (`LabelCase.sentence`).
  public static func label(_ name: String) -> String {
    switch name {
    case "five_hour": "5-hour"
    case "seven_day": "Weekly"
    case "seven_day_opus": "Weekly Opus"
    case "seven_day_sonnet": "Weekly Sonnet"
    default: LabelCase.sentence(name.replacingOccurrences(of: "_", with: " "))
    }
  }

  /// A reset time in `timeZone` (the device's by default): the time alone when it's the
  /// same day as `now` (`14:00`), else the weekday too (`Fri 13:00`), and the date when
  /// it's a week or more away (`Fri 21 Nov 13:00`); the zone's tag after it
  /// (`zoneTag(_:)`), so a reader can tell whose local time it is.
  public static func time(_ date: Date, now: Date, timeZone: TimeZone = .current) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_AU")
    formatter.timeZone = timeZone
    formatter.dateFormat =
      if calendar.isDate(date, inSameDayAs: now) {
        "HH:mm"
      } else if abs(date.timeIntervalSince(now)) < 6 * 86_400 {
        "EEE HH:mm"
      } else {
        "EEE d MMM HH:mm"
      }
    return "\(formatter.string(from: date)) \(zoneTag(timeZone))"
  }

  /// A zone's short tag: the city of its identifier, its first three letters in
  /// capitals (`Australia/Melbourne` → `MEL`, `America/New_York` → `NEW`); a zone whose
  /// identifier names no city (`GMT`, `UTC`) its own abbreviation.
  public static func zoneTag(_ timeZone: TimeZone) -> String {
    let identifier = timeZone.identifier
    guard identifier.contains("/"), let city = identifier.split(separator: "/").last else {
      return identifier
    }
    return String(city.prefix(3)).uppercased()
  }
}
