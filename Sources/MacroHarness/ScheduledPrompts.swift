import Foundation
import MacsSharedCore

// A scheduled prompt (fx-microprotocol 7.20.0, `docs/scheduled-prompts.md`): a line an agent
// asked to get at a time. The harness sends one `scheduled-prompts` event per microspace
// (the last value; an empty list clears it), and a front end draws a Schedule row from it:
// Agent | Prompt | Schedule | Next due. The words are arch's design
// (`docs/2026-12-02-scheduled-prompts-design.md`, "What the user sees").

/// When a scheduled prompt runs: exactly one of `at`, `every` and `calendar`.
public struct PromptSchedule: Equatable, Hashable, Sendable {
  /// Once, at a date-time with its offset (`2026-12-02T18:00:00+11:00`).
  public var at: String?
  /// An interval of at least an hour (`2h`, `1d`).
  public var every: String?
  /// A rule in local time (`daily 18:00`, `weekdays 09:00`, `mon,thu 08:30`).
  public var calendar: String?
  /// How late a run may still start (an interval); nil for the harness's default.
  public var grace: String?

  public init(at: String? = nil, every: String? = nil, calendar: String? = nil, grace: String? = nil) {
    self.at = at
    self.every = every
    self.calendar = calendar
    self.grace = grace
  }

  init(object: [String: Any]) {
    func text(_ key: String) -> String? { (object[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
    self.init(at: text("at"), every: text("every"), calendar: text("calendar"), grace: text("grace"))
  }

  /// The schedule in a few words: `once at 18:00 Tue`, `every 2h`, `weekdays 09:00`. The
  /// `at` time is shown in `timeZone`; a value this build can't read is shown as sent.
  public func words(timeZone: TimeZone = .current) -> String {
    if let at {
      guard let date = PromptTime.date(at) else { return "once at " + (UntrustedText.display(at) ?? "") }
      return "once at " + PromptTime.format(date, "HH:mm EEE", timeZone)
    }
    if let every { return "every " + (UntrustedText.display(every) ?? "") }
    if let calendar { return UntrustedText.display(calendar) ?? "" }
    return "no schedule"
  }
}

/// A reminder's stored tool call (arch's 100857 design): `run-shell` with a command, or a
/// curated script by its tool name, with the arguments the agent would pass.
public struct ReminderCall: Equatable, Hashable, Sendable {
  /// `run-shell`, or a script's tool name.
  public var tool: String
  /// `run-shell`'s `command`; nil for a script.
  public var command: String?
  /// Whether the stored call asks to run unsandboxed (only a literal `true` counts).
  public var unsandboxed: Bool

  public init(tool: String, command: String? = nil, unsandboxed: Bool = false) {
    self.tool = tool
    self.command = command
    self.unsandboxed = unsandboxed
  }

  /// Decodes one; nil without a `tool`. `args` is optional.
  init?(object: [String: Any]) {
    guard let tool = object["tool"] as? String, !tool.isEmpty else { return nil }
    let args = object["args"] as? [String: Any] ?? [:]
    self.init(
      tool: tool, command: (args["command"] as? String).flatMap { $0.isEmpty ? nil : $0 },
      unsandboxed: HarnessMessage.Fields(args).bool("unsandboxed") ?? false)
  }

  /// The call in a few words, cleaned for display: the command for `run-shell`, else the
  /// script's name.
  public var words: String {
    let name = UntrustedText.display(tool, max: 80) ?? ""
    guard tool == "run-shell", let command else { return name }
    return UntrustedText.display(command, max: 200) ?? name
  }
}

/// One scheduled prompt, as the harness holds it.
public struct ScheduledPrompt: Equatable, Hashable, Sendable, Identifiable {
  /// The schedule's id, made by the harness.
  public var id: String
  /// The owning agent's start stamp: it outlives a rename.
  public var stamp: String
  /// The agent's name, for display.
  public var name: String
  /// The agent's macromail address; nil when it has none.
  public var address: String?
  /// The line the agent gets when it is due; an agent wrote it, so show it through `shownPrompt`.
  public var prompt: String
  /// What it is called in lists (an agent wrote it: `shownLabel`).
  public var label: String
  public var schedule: PromptSchedule
  /// When it was made, a date-time with its offset.
  public var created: String
  /// When it runs next, a date-time with its offset.
  public var nextDue: String
  /// When it last ran; nil until it has.
  public var lastRan: String?
  /// It has fired and its turn has not started (mitp 7.20.0's `queued`); false when absent.
  public var queued: Bool
  /// The tool call it runs instead of a prompt (`reminder-calls`); nil for a prompt.
  public var call: ReminderCall?
  /// The call's timeout in seconds; nil for the default (60).
  public var timeout: Int?
  /// The last run's exit code (`-1`: timed out or lost); nil before a first run.
  public var lastExit: Int?
  /// A call is running now; false when absent.
  public var running: Bool
  /// The reminder is on (the `reminder-switch` feature's `enabled`); true when absent. An off
  /// reminder keeps its schedule and never fires.
  public var enabled: Bool

  public init(
    id: String, stamp: String = "", name: String = "", address: String? = nil, prompt: String = "",
    label: String = "", schedule: PromptSchedule = PromptSchedule(), created: String = "",
    nextDue: String = "", lastRan: String? = nil, queued: Bool = false,
    call: ReminderCall? = nil, timeout: Int? = nil, lastExit: Int? = nil, running: Bool = false,
    enabled: Bool = true
  ) {
    self.enabled = enabled
    self.queued = queued
    self.call = call
    self.timeout = timeout
    self.lastExit = lastExit
    self.running = running
    self.id = id
    self.stamp = stamp
    self.name = name
    self.address = address
    self.prompt = prompt
    self.label = label
    self.schedule = schedule
    self.created = created
    self.nextDue = nextDue
    self.lastRan = lastRan
  }

  /// Decodes one; nil without an `id`. Every other field is optional, as the wire says.
  public init?(object: [String: Any]) {
    guard let id = object["id"] as? String, !id.isEmpty else { return nil }
    func text(_ key: String) -> String { object[key] as? String ?? "" }
    let strict = HarnessMessage.Fields(object)
    self.init(
      id: id, stamp: text("stamp"), name: text("name"),
      address: (object["address"] as? String).flatMap { $0.isEmpty ? nil : $0 },
      prompt: text("prompt"), label: text("label"),
      schedule: PromptSchedule(object: object["schedule"] as? [String: Any] ?? [:]),
      created: text("created"), nextDue: text("next_due"),
      lastRan: (object["last_ran"] as? String).flatMap { $0.isEmpty ? nil : $0 },
      queued: object["queued"] as? Bool ?? false,
      call: (object["call"] as? [String: Any]).flatMap { ReminderCall(object: $0) },
      timeout: strict.int("timeout"), lastExit: strict.int("last_exit"),
      running: strict.bool("running") ?? false, enabled: strict.bool("enabled") ?? true)
  }

  /// Whether it runs a tool call instead of a prompt.
  public var runsCall: Bool { call != nil }

  /// What a list shows for the reminder's action: the call's words, else the prompt's.
  public var shownAction: String { call?.words ?? shownPrompt }

  /// The call's timeout in words (`60 s`, `5 min`; `60 s` when unset); empty for a prompt.
  public var timeoutText: String {
    guard call != nil else { return "" }
    let seconds = timeout ?? 60
    return seconds >= 120 && seconds % 60 == 0 ? "\(seconds / 60) min" : "\(seconds) s"
  }

  /// The last run in words: `ok` for exit 0, `exit 2`, `timed out or lost` for `-1`; empty
  /// for a prompt or before a first run.
  public var lastExitText: String {
    guard call != nil, let lastExit else { return "" }
    switch lastExit {
    case 0: return "ok"
    case -1: return "timed out or lost"
    default: return "exit \(lastExit)"
    }
  }

  /// The label, cleaned for display; the prompt's first words when it has none, then the call's.
  public var shownLabel: String {
    UntrustedText.display(label) ?? UntrustedText.display(prompt) ?? call?.words ?? "(no label)"
  }

  /// The whole prompt, cleaned for a tooltip.
  public var shownPrompt: String { UntrustedText.display(prompt, max: 2000) ?? "" }

  /// The agent's name for display, cleaned.
  public var shownAgent: String { UntrustedText.display(name) ?? "" }

  /// When it runs next: the time alone today, with the day otherwise (`18:00`, `Wed 3 Dec 09:00`);
  /// empty when the time can't be read.
  public func nextDueText(now: Date = Date(), timeZone: TimeZone = .current) -> String {
    guard let date = PromptTime.date(nextDue) else { return "" }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    return PromptTime.format(
      date, calendar.isDate(date, inSameDayAs: now) ? "HH:mm" : "EEE d MMM HH:mm", timeZone)
  }
}

/// What a reminder's state row says (140744): `on`, `off`, or `inactive` (on, but its agent
/// runs nowhere, so it is skipped when due). One rule for both apps.
public enum ReminderState: Equatable, Sendable {
  case on
  case off
  case inactive

  /// "On", "Off" or "Off while the agent is inactive".
  public var words: String {
    switch self {
    case .on: "On"
    case .off: "Off"
    case .inactive: "Off while the agent is inactive"
    }
  }
}

extension ScheduledPrompt {
  /// The reminder's state given its agent's. Off wins. An agent is inactive when its status is
  /// in the Off group (`sessionRuns` false makes a held agent so) and isn't `activeElsewhere`,
  /// where another window's harness runs it. An asleep agent is Resting, so on.
  public func state(agent: AgentStatus, sessionRuns: Bool = true) -> ReminderState {
    if !enabled { return .off }
    if agent != .activeElsewhere, agent.level2(sessionRuns: sessionRuns) == .off { return .inactive }
    return .on
  }

  /// Whether it can be switched on: not a one-off whose time has passed.
  public func canSwitchOn(now: Date = Date()) -> Bool {
    guard let at = schedule.at, let date = PromptTime.date(at) else { return true }
    return date > now
  }

  /// The reminder row's words (reminder countdown design, scki-1): the countdown to `next_due`,
  /// rounded up and ticking each minute (`in 12m`, `in 2h 5m`, `in 3d 4h`; zero parts left
  /// out), or `due 20:00` (`due Tue 09:00` beyond today) while `queued` or once `next_due` has
  /// passed; empty when `next_due` can't be read. `NavState.reminder` decides Due itself and
  /// uses `clockText` for its words, so the state and the words can't disagree.
  public func rowTime(now: Date = Date(), timeZone: TimeZone = .current) -> String {
    guard let date = PromptTime.date(nextDue) else { return "" }
    let left = date.timeIntervalSince(now)
    if queued || left <= 0 { return "due " + clockText(now: now, timeZone: timeZone) }
    return "in " + Self.countdown(left)
  }

  /// `next_due` as a clock time: `20:00` today, `Tue 09:00` beyond; empty when it can't be read.
  public func clockText(now: Date = Date(), timeZone: TimeZone = .current) -> String {
    guard let date = PromptTime.date(nextDue) else { return "" }
    return Self.clock(date, now: now, timeZone: timeZone)
  }

  /// When `rowTime`'s words next change: the next whole minute counted back from `next_due`
  /// (`due - 60 * (ceil(left / 60) - 1)`). Nil when `next_due` can't be read, or is a minute
  /// or less away, or past (the Due span's edges take over).
  public func nextWordsChange(now: Date = Date()) -> Date? {
    guard let date = PromptTime.date(nextDue) else { return nil }
    let minutes = (date.timeIntervalSince(now) / 60).rounded(.up)
    guard minutes > 1 else { return nil }
    return date.addingTimeInterval(-60 * (minutes - 1))
  }

  static func clock(_ date: Date, now: Date, timeZone: TimeZone) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let today = calendar.isDate(date, inSameDayAs: now)
    return PromptTime.format(date, today ? "HH:mm" : "EEE HH:mm", timeZone)
  }

  /// `12m`, `2h 5m`, `3d 4h`, from seconds left (positive), rounded up.
  static func countdown(_ left: TimeInterval) -> String {
    let minutes = Int((left / 60).rounded(.up))
    if minutes < 60 { return "\(minutes)m" }
    if minutes < 1440 {
      let hours = minutes / 60, rest = minutes % 60
      return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
    }
    let hoursTotal = Int((left / 3600).rounded(.up))
    let days = hoursTotal / 24, hours = hoursTotal % 24
    return hours == 0 ? "\(days)d" : "\(days)d \(hours)h"
  }
}

/// The scheduled prompts (reminders) of every microspace, the last value of each, and by the
/// owning agent's start stamp: a reminder row sits under its agent, and the stamp survives a
/// rename.
public struct ScheduledPromptBoard: Equatable, Sendable {
  private var byMicrospace: [String: [ScheduledPrompt]] = [:]
  private var byStamp: [String: [ScheduledPrompt]] = [:]

  public init() {}

  /// A `scheduled-prompts` event: it replaces the microspace's list; an empty one clears it.
  public mutating func apply(microspace: String, prompts: [ScheduledPrompt]) {
    byMicrospace[microspace] = prompts.isEmpty ? nil : Self.sorted(prompts)
    byStamp = Dictionary(
      grouping: byMicrospace.values.joined().filter { !$0.stamp.isEmpty }, by: \.stamp
    ).mapValues(Self.sorted)
  }

  /// The agent's reminders, soonest first, from every microspace that lists it.
  public func reminders(forStamp stamp: String) -> [ScheduledPrompt] { byStamp[stamp] ?? [] }

  /// Whether the agent has a reminder: it lists in Active, active or not.
  public func hasReminders(stamp: String) -> Bool { byStamp[stamp] != nil }

  /// The microspace's prompts, soonest first (`next_due`; ties by label, then id).
  public func prompts(for microspace: String) -> [ScheduledPrompt] { byMicrospace[microspace] ?? [] }

  /// How many the microspace holds: the Schedule row's count, `Schedule (3)`.
  public func count(for microspace: String) -> Int { byMicrospace[microspace]?.count ?? 0 }

  /// Whether the microspace has any: the Schedule row shows only then.
  public func hasPrompts(for microspace: String) -> Bool { count(for: microspace) > 0 }

  /// The Schedule row's title: `Schedule (3)`. The Schedule row goes with the reminder rows
  /// (macs-4, isos-2); this stays so a pinned older app still builds.
  public func rowTitle(for microspace: String) -> String { "Schedule (\(count(for: microspace)))" }

  static func sorted(_ prompts: [ScheduledPrompt]) -> [ScheduledPrompt] {
    // each next_due is parsed once, not in the comparator
    prompts.map { ($0, PromptTime.date($0.nextDue) ?? .distantFuture) }.sorted { a, b in
      if a.1 != b.1 { return a.1 < b.1 }
      if a.0.label != b.0.label { return a.0.label < b.0.label }
      return a.0.id < b.0.id
    }.map(\.0)
  }
}

/// The wire's date-times: RFC 3339 with an offset.
enum PromptTime {
  static func date(_ text: String) -> Date? {
    let plain = ISO8601DateFormatter()
    if let date = plain.date(from: text) { return date }
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return fractional.date(from: text)
  }

  static func format(_ date: Date, _ pattern: String, _ timeZone: TimeZone) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = pattern
    return formatter.string(from: date)
  }
}
