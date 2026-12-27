import Foundation

/// Starting a stopped agent lifts its stop (macs-10, item 101150): Start, Restart or Wake on
/// an agent another agent stopped first warns, naming who stopped it and when. The words live
/// here so FXMacroscope and FXIsoscope ask the same question (082039).

/// The verb that lifts a stop.
public enum StopLiftVerb: Equatable, Sendable {
  case start, restart, wake

  public var word: String {
    switch self {
    case .start: "Start"
    case .restart: "Restart"
    case .wake: "Wake"
    }
  }

  public var gerund: String {
    switch self {
    case .start: "Starting"
    case .restart: "Restarting"
    case .wake: "Waking"
    }
  }
}

/// The warning before lifting stops another agent set: one line per stopped agent.
public struct StopLiftQuestion: Equatable, Sendable {
  public struct Line: Equatable, Sendable {
    /// The stopped agent, as `CODE/NAME` where it has one.
    public let agent: String
    /// Who stopped it: `CODE/NAME` from the agent list, else the raw `CODE/STAMP`.
    public let stopper: String
    /// When: `08:11` today, `Thu 08:11` on another day; nil when the stop has no time.
    public let at: String?

    public init(agent: String, stopper: String, at: String?) {
      self.agent = agent
      self.stopper = stopper
      self.at = at
    }

    public var stopped: String {
      at.map { "\(stopper) stopped it at \($0)." } ?? "\(stopper) stopped it."
    }
  }

  public let verb: StopLiftVerb
  public let lines: [Line]

  public init(verb: StopLiftVerb, lines: [Line]) {
    self.verb = verb
    self.lines = lines
  }

  public var title: String {
    lines.count == 1
      ? "\(verb.word) \(lines[0].agent)?" : "\(verb.word) \(lines.count) stopped agents?"
  }

  public var message: String {
    if lines.count == 1 { return "\(lines[0].stopped) \(verb.gerund) it lifts that stop." }
    let each = lines.map { "\($0.agent): \($0.stopped)" }
    return (each + ["\(verb.gerund) them lifts those stops."]).joined(separator: "\n")
  }

  public var confirmButton: String { "\(verb.word) Anyway" }

  /// `at` as the warning shows it: the time alone on `now`'s day, else the weekday too.
  public static func time(_ at: Date, now: Date, calendar: Calendar) -> String {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.calendar = calendar
    format.timeZone = calendar.timeZone
    format.dateFormat = calendar.isDate(at, inSameDayAs: now) ? "HH:mm" : "EEE HH:mm"
    return format.string(from: at)
  }
}
