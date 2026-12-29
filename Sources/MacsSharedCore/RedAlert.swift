import Foundation

// A Red Alert on the wire (item 093438; arch's `docs/designs/2026-12-22-090533-red-alert-stops-everything-design.md`,
// "scki, macs, isos"): the hub's `red-alert` broadcast, and what the one shared banner shows.
// Foundation only, so the Mac and the phone draw the one banner.

/// The Red Alert that is on: its topic, when it started, who declared it, whether it holds the
/// build queue, and how many agents hold its stop mark in the hub.
public struct RedAlert: Equatable, Hashable, Sendable {
  public var topic: String
  /// RFC 3339 with its offset, as the record holds it.
  public var started: String
  /// Who declared it (`"felix"` or an agent's address); nil when the hub names none.
  public var by: String?
  /// The build limit the user set during the alert; nil when none.
  public var builds: Int?
  /// The addresses of the agents holding a `red-alert` stop mark in this hub.
  public var held: [String]

  public init(
    topic: String, started: String, by: String? = nil, builds: Int? = nil, held: [String] = []
  ) {
    self.topic = topic
    self.started = started
    self.by = by
    self.builds = builds
    self.held = held
  }

  /// An alert in a decoded JSON object; nil without a `topic` and a `started`. `by`, `builds`
  /// and `held` are optional, since an older hub does not send them.
  public init?(object: [String: Any]) {
    guard let topic = object["topic"] as? String, let started = object["started"] as? String
    else { return nil }
    self.init(
      topic: topic, started: started, by: object["by"] as? String,
      builds: UsageSpendJSON.integer(object["builds"]),
      held: object["held"] as? [String] ?? [])
  }

  /// When it started; nil when `started` is not RFC 3339.
  public var startedDate: Date? {
    let plain = ISO8601DateFormatter()
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return plain.date(from: started) ?? fractional.date(from: started)
  }

  /// The start time in the device's time zone, as `22:05`; the raw text when it cannot be read.
  public var startedText: String { startedText(in: .current) }

  /// The start time in `timeZone`, as `22:05`; the raw text when it cannot be read.
  public func startedText(in timeZone: TimeZone) -> String {
    guard let date = startedDate else { return started }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_AU_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = "HH:mm"
    return formatter.string(from: date)
  }

  /// The banner's lines, shared by every app.
  public var bannerTitle: String { "Red Alert: \(topic)" }

  public var bannerDetail: String { bannerDetail(in: .current) }

  /// The detail line with the start time in `timeZone`, tagged by the zone's city (`20:05 MEL`).
  public func bannerDetail(in timeZone: TimeZone) -> String {
    let agents = held.count == 1 ? "1 agent held" : "\(held.count) agents held"
    guard startedDate != nil else { return agents }
    return "since \(startedText(in: timeZone)) \(Self.zoneTag(timeZone)), \(agents)"
  }

  /// A zone's short tag: the first three capitals of its city (`Australia/Melbourne` is `MEL`); the identifier when it names no city.
  static func zoneTag(_ timeZone: TimeZone) -> String {
    let identifier = timeZone.identifier
    guard identifier.contains("/"), let city = identifier.split(separator: "/").last else {
      return identifier
    }
    return String(city.prefix(3)).uppercased()
  }
}

/// What a client asks of the hub's Red Alert (the `red-alert` request's `action`).
public enum RedAlertAction: String, Equatable, Sendable {
  case declare
  case off
  case status
  case letAllGo = "let-all-go"
}

/// The banner's two buttons, and whether one is waiting for the hub's answer: each shows at once
/// that it was heard, with a spinner until `red-alert-answer`.
public struct RedAlertBanner: Equatable, Sendable {
  public var alert: RedAlert
  public var waiting: RedAlertAction?

  public init(alert: RedAlert, waiting: RedAlertAction? = nil) {
    self.alert = alert
    self.waiting = waiting
  }

  /// A button was pressed: only Let all go and End start a wait, and never while one is on.
  public mutating func press(_ action: RedAlertAction) -> Bool {
    guard waiting == nil, action == .letAllGo || action == .off else { return false }
    waiting = action
    return true
  }

  /// The hub answered (or the alert ended): the buttons come back.
  public mutating func answered() { waiting = nil }

  public func showsSpinner(for action: RedAlertAction) -> Bool { waiting == action }
  public var buttonsEnabled: Bool { waiting == nil }
}
