import Foundation
import MacsSharedCore

// The audit trail (UX wave 3, design `docs/audit-trail-design.md`, arch): the entry kinds the
// merged trail adds (`notification`, `harness`), what makes an entry notable, the presets above
// the filter bar, and `AuditTrailRows`, the one folding of the entries into the list's rows
// that FXMacroscope and FXIsoscope both draw. Pure: no view, no clock.

/// The kinds of the audit log, as the entry's `kind` writes them.
public enum AuditKind {
  public static let toolCall = "tool-call"
  public static let approval = "approval"
  public static let scriptRun = "script-run"
  public static let agent = "agent"
  public static let mail = "mail"
  public static let audit = "audit"
  public static let notification = "notification"
  public static let harness = "harness"
  /// What the phone's nanoagents did (fx-microprotocol 6.1.0), written by maha on the phone's
  /// report. Never notable.
  public static let nano = "nano"
  /// What the sandbox refused (fx-microprotocol 6.9.0), written by miha: `denied`.
  public static let sandbox = "sandbox"
  /// A change to what an agent may do (6.9.0): `rules`. Always notable.
  public static let config = "config"
  /// Who reached the harness (6.9.0): `refused`, `paired`, `forgotten`. Always notable.
  public static let access = "access"
  /// The place the agents are given (6.14.0, docs/place.md), written by maha: `shared`,
  /// `changed`, `withdrawn`, `refused`. The place itself is never in the log. Neither notable,
  /// routine nor an alert.
  public static let place = "place"

  /// Every kind the log has, for the filter's choices before an entry of one has arrived.
  public static let known = [
    toolCall, approval, scriptRun, agent, mail, audit, notification, harness, nano, sandbox, config,
    access, place,
  ]
}

/// Why a reported script was pushed (fx-microprotocol 6.14.0): the `why` of a `notification`
/// `alerted` with `what` `script`. A value a newer harness writes isn't one of these
/// (`init(wire:)` is nil), and its row says plain "Script alert".
public enum AuditScriptAlertReason: Equatable, Hashable, Sendable {
  /// No earlier run of the script in the chain.
  case new
  /// Earlier runs, none of this version of the script file.
  case changed
  /// The script file is known, its helper modules are not.
  case helpersChanged
  /// The script asked for a push on every run (`notify`).
  case notify

  public init?(wire: String) {
    switch wire {
    case "new": self = .new
    case "changed": self = .changed
    case "helpers-changed": self = .helpersChanged
    case "notify": self = .notify
    default: return nil
    }
  }

  /// The reason in words, for a folded row: `new script`, `changed script`, `helpers changed`,
  /// `every run`.
  public var words: String {
    switch self {
    case .new: "new script"
    case .changed: "changed script"
    case .helpersChanged: "helpers changed"
    case .notify: "every run"
    }
  }
}

/// The `event` of a `notification` entry.
public enum AuditNotificationEvent {
  public static let asked = "asked"
  public static let shown = "shown"
  public static let dismissed = "dismissed"
  public static let ended = "ended"
  /// A push or banner that answers no ask (6.9.0): an alert, a crash, a reported script. Its
  /// `about` is the `seq` of the entry that caused it, so a row folds it.
  public static let alerted = "alerted"
  /// Written by older harnesses only (6.9.0 stopped writing it); it still folds as it did.
  public static let pushFailed = "push-failed"
}

extension AuditEntry {
  /// The kind's event (`agent`, `audit`, `notification` and `harness` entries have one).
  public var event: String? { fields["event"]?.string }

  /// The ask a `notification` or an `approval` is about: the gate's serial as text (an
  /// integer on the wire is read as its text), or `held` for Macromail's.
  public var ask: String? {
    switch fields["ask"] {
    case .string(let text)?: return text.isEmpty ? nil : text
    case .int(let number)?: return String(number)
    default: return nil
    }
  }

  /// An `asked`'s, `dismissed`'s or `ended`'s kind of ask: `approval`, `question` or `held`.
  public var askKind: String? { fields["ask_kind"]?.string }

  /// `agent` or `mover`: who an ask is from; nil on an entry that doesn't say.
  public var sessionKind: String? { fields["session_kind"]?.string }

  /// Whether a notable entry: what the badge counts as new (what Reports counted). A
  /// `script-run`; a `tool-call` of the `release` or `install` category; an `agent`
  /// `started` by another agent (it has a `by`); a `harness` `resume-queue`; a `mail` that is
  /// the first an agent got from anyone but its starter (`first_from_other`); an `audit`
  /// `break`. A `nano` entry never is, whatever its event (an allowed push too): they are
  /// the user's own chats on the phone in his hand, and the badge means something happened on the
  /// Mac while he looked away.
  ///
  /// Since fx-microprotocol 6.9.0 also: an `agent` `deleted` or `archived`; every `config` and
  /// `access` entry; a `sandbox` `denied` with `fence` true. Every other kind, and any this
  /// build does not know, is not notable (an ordinary sandbox denial is shown, not counted).
  ///
  /// Since fx-microprotocol 6.14.0 (scki-1 of arch's
  /// `docs/2026-11-27-reported-script-notifications-design.md`): a `script-run` of a git script
  /// (`gitScripts`) is no longer notable, so the badge stops counting their routine runs; any
  /// other script, and every script added later, still is; and a `notification` `alerted` with
  /// `what` `script` (a push for a new or changed script) is.
  ///
  /// Since fx-microprotocol 7.17.0 an `archived` with `by` `auto` (the harness archiving a
  /// finished helper) is not notable; a hand archive, and a `deleted` of any `by` (the
  /// sweep too), still are.
  public var isNotable: Bool {
    switch kind {
    case AuditKind.scriptRun:
      return !Self.gitScripts.contains(script ?? "")
    case AuditKind.notification:
      return event == AuditNotificationEvent.alerted && fields["what"]?.string == "script"
    case AuditKind.toolCall:
      return category == "release" || category == "install"
    case AuditKind.agent:
      if event == "archived" { return fields["by"]?.string != "auto" }
      if event == "deleted" { return true }
      return event == "started" && !(fields["by"]?.string ?? "").isEmpty
    case AuditKind.harness:
      return event == "resume-queue"
    case AuditKind.mail:
      return fields["first_from_other"]?.bool == true
    case AuditKind.audit:
      return event == "break"
    case AuditKind.config, AuditKind.access:
      return true
    case AuditKind.sandbox:
      if event == "reported" { return true }
      if event == "denied" { return isFence || Self.webReadDetails.contains(detail) }
      return false
    default:
      return false
    }
  }

  /// The `detail`s of a `sandbox` `denied` that a web-read cap gave (fx-microprotocol 7.6.0):
  /// `read-cap` (the hourly cap, the first refusal), `read-cap-again` (the rest) and
  /// `send-cap` (a connection cut off at 4 KB sent). Each is notable.
  static let webReadDetails: Set<String> = ["read-cap", "read-cap-again", "send-cap"]

  private var webReadTarget: String { fields["target_host"]?.string ?? "a host" }

  private var detail: String { fields["detail"]?.string ?? "" }

  /// A `place` entry's `source_name` (6.14.0): the device's model ("iPhone 17 Pro"), never the
  /// user's own name for it; nil when the entry doesn't say.
  public var placeSourceName: String? {
    guard let name = fields["source_name"]?.string, !name.isEmpty else { return nil }
    return name
  }

  /// A `sandbox` denial of the audit directory (`fence` is written only when true): an alert.
  public var isFence: Bool { fields["fence"]?.bool == true }

  /// The reported scripts whose runs are routine and no longer move the badge
  /// (`audit::GIT_SCRIPTS`, fx-microprotocol 6.14.0): a named list, so any other name stays
  /// notable.
  public static let gitScripts: Set<String> = ["git-push", "git-branch-delete", "git-update-branch"]

  /// The script's name: a `script-run`'s, or the script a push (`alerted` with `what` `script`)
  /// is for (6.14.0); nil when the entry doesn't say.
  public var script: String? {
    guard let name = fields["script"]?.string, !name.isEmpty else { return nil }
    return name
  }

  /// A `script-run`'s `helpers_sha` (6.14.0): the hash of the `_`-prefixed helper modules beside
  /// the script; nil when it has none, and from an older harness.
  public var helpersSha: String? {
    guard let sha = fields["helpers_sha"]?.string, !sha.isEmpty else { return nil }
    return sha
  }

  /// Whether a `script-run`'s script asked for a push on each run (`notify: true` in its front
  /// matter; written only when true, 6.14.0).
  public var scriptNotifies: Bool { fields["notify"]?.bool == true }

  /// Why a script was pushed (6.14.0): the `why` of an `alerted` with `what` `script`; nil for
  /// anything else, and for a value this build doesn't know (the row then says "Script alert").
  public var scriptAlertReason: AuditScriptAlertReason? {
    guard kind == AuditKind.notification, event == AuditNotificationEvent.alerted,
      fields["what"]?.string == "script", let why = fields["why"]?.string
    else { return nil }
    return AuditScriptAlertReason(wire: why)
  }

  /// Whether the default view (Actions) hides it, as `audit::is_routine` says (6.9.0): a
  /// `tool-call` whose `sandboxed` is the bool `true`, with no `category` and an outcome of `ok`
  /// or `error`; a `harness` `started`; an `audit` `trimmed`, `torn` or `dropped`. It fails
  /// towards showing: a call with no `sandboxed`, one that is not a bool, or an outcome this
  /// build does not know (`declined`, `interrupted`, a newer writer's) is not routine. A folded
  /// entry is never routine. Nothing routine is notable or an alert.
  public var isRoutine: Bool {
    switch kind {
    case AuditKind.toolCall:
      return sandboxed == true && category == nil && (outcome == "ok" || outcome == "error")
    case AuditKind.harness:
      return event == "started"
    case AuditKind.audit:
      return event == "trimmed" || event == "torn" || event == "dropped"
    default:
      return false
    }
  }

  /// Whether it is surfaced (a banner on the Mac, a push to the phones), as `audit::is_alert`
  /// says (6.9.0): an `audit` `break`; an `access` `refused`; a `sandbox` `denied` with `fence`
  /// true. Every alert is notable. A crash, an ordinary denial and a stop are not alerts.
  public var isAlert: Bool {
    switch kind {
    case AuditKind.audit: return event == "break"
    case AuditKind.access: return event == "refused"
    case AuditKind.sandbox:
      // since fx-microprotocol 7.6.0 also the first refusal by the web-read cap in the hour
      return event == "denied" && (isFence || detail == "read-cap")
    default: return false
    }
  }

  /// A `notification` entry that answers no ask (6.9.0): an `alerted`, or a `shown` of `what`
  /// `alert`. Its `about` is the `seq` of the entry it is about.
  public var isAlertNotification: Bool {
    guard kind == AuditKind.notification else { return false }
    return event == AuditNotificationEvent.alerted
      || (event == AuditNotificationEvent.shown && fields["what"]?.string == "alert")
  }

  /// The `seq` of the entry an alert notification is about.
  public var about: Int? { fields["about"]?.int }

  /// The words of a row for the kinds 6.9.0 added, and for its new events of old kinds; nil for
  /// any other entry, which the app words as before. `Denied: network to example.com:443 (×2)`,
  /// `Denied: file (…)`, `Sandbox rules changed`, `Refused 4 remote requests from 192.168.1.77`,
  /// `Phone paired`, `Phone forgotten`, `Deleted arch/designer-7 (3 files)`, `Opened a
  /// five-minute pass`, `Granted a read pass for example.com`, and an alert's push or banner.
  public var eventHeadline: String? {
    switch kind {
    case AuditKind.sandbox where event == "reported":
      return "Web read, not on the allow list: \(webReadTarget)"
    case AuditKind.sandbox where event == "denied" && detail == "send-cap":
      return "Web read cut off at 4 KB sent: \(webReadTarget)"
    case AuditKind.sandbox where event == "denied" && (detail == "read-cap" || detail == "read-cap-again"):
      return "Web read refused, past the hourly limit: \(webReadTarget)"
    case AuditKind.sandbox where event == "denied":
      let times = (fields["count"]?.int).flatMap { $0 > 1 ? " (×\($0))" : nil } ?? ""
      if fields["op"]?.string == "network" {
        let host = fields["target_host"]?.string ?? "a host"
        let port = fields["target_port"]?.int.map { ":\($0)" } ?? ""
        return "Denied: network to \(host)\(port)\(times)"
      }
      let detail = fields["detail"]?.string ?? ""
      return "Denied: \(fields["op"]?.string ?? "access")\(detail.isEmpty ? "" : " (\(detail))")\(times)"
    case AuditKind.config where event == "rules":
      return "Sandbox rules changed"
    case AuditKind.access:
      switch event {
      case "refused"?:
        let count = max(1, fields["count"]?.int ?? 1)
        let from = fields["remote"]?.string.map { " from \($0)" } ?? ""
        return "Refused \(count) remote \(count == 1 ? "request" : "requests")\(from)"
      case "paired"?: return "Phone paired"
      case "forgotten"?: return "Phone forgotten"
      default: return nil
      }
    case AuditKind.place:
      switch event {
      case "shared"?: return "Location shared\(placeSourceName.map { " from \($0)" } ?? "")"
      case "changed"?: return "Location changed\(placeSourceName.map { " from \($0)" } ?? "")"
      case "withdrawn"?:
        switch fields["why"]?.string {
        case "stale"?: return "Location withdrawn: not reported lately"
        case "off"?: return "Location withdrawn: sharing turned off"
        default: return "Location withdrawn"
        }
      case "refused"?: return "Location refused\(placeSourceName.map { " from \($0)" } ?? "")"
      default: return nil
      }
    case AuditKind.agent where event == "deleted" || event == "archived":
      let verb = event == "deleted" ? "Deleted" : "Archived"
      let files = fields["segments"]?.int.map { " (\($0) \($0 == 1 ? "file" : "files"))" } ?? ""
      return "\(verb) \(agent ?? "agent")\(files)"
    case AuditKind.approval:
      switch fields["grants"]?.string {
      case nil, ""?: return nil
      case "five-minutes"?: return "Opened a five-minute pass"
      case "read-pass"?:
        let host = fields["pass_host"]?.string.map { " for \($0)" } ?? ""
        return "Granted a read pass\(host)"
      case let other?: return "Granted \(other)"
      }
    case AuditKind.notification where isAlertNotification:
      let what =
        switch fields["what"]?.string {
        case "crash"?: "Crash alert"
        case "script"?: "Script alert"
        case "web-read"?: "Web read alert"
        default: "Alert"
        }
      // A push for a script says why (6.14.0): "Pushed: changed script, to 2 phones"; with no
      // phone reached it is "Script alert: changed script". An unknown `why` reads as before.
      if let reason = scriptAlertReason {
        guard let count = fields["pushed"]?.int, count > 0 else { return "\(what): \(reason.words)" }
        return "Pushed: \(reason.words), to \(count) \(count == 1 ? "phone" : "phones")"
      }
      let place = fields["client"]?.string.map { " shown on the \($0 == "phone" ? "iPhone" : "Mac")" }
      let pushed = (fields["pushed"]?.int).flatMap { $0 > 0 ? $0 : nil }
        .map { " pushed to \($0) \($0 == 1 ? "phone" : "phones")" }
      return what + (pushed ?? place ?? "")
    default:
      return nil
    }
  }
}

/// The choices above the filter bar. Each is a filter the existing query takes, and the full
/// bar stays beside them.
public enum AuditPreset: String, CaseIterable, Equatable, Sendable {
  /// Everything but the routine entries (`AuditEntry.isRoutine`): the default view
  /// (`defaultPreset`), fx-microprotocol 6.9.0. A sandboxed read is in the chain, and here only
  /// under All.
  case actions
  case all
  /// What bears on trust (6.9.0): the `sandbox`, `access`, `config` and `audit` entries, and
  /// the `approval`s that granted a pass (`keeps(_:)` takes out the rest of the `approval`s: kinds
  /// are ANDed, so the filter alone can't say it).
  case security
  case notifications
  case releasesAndInstalls
  case agents
  case mail
  /// What the phone's nanoagents did (kind `nano`).
  case nanoagents

  /// The preset the trail opens with.
  public static let defaultPreset = AuditPreset.actions

  /// Whether the preset shows this entry, for what its filter can't say: Security keeps an
  /// `approval` only when it granted a pass. Every other preset's filter is the whole of it.
  public func keeps(_ entry: AuditEntry) -> Bool {
    switch self {
    case .security:
      guard entry.kind == AuditKind.approval else { return true }
      return !(entry.fields["grants"]?.string ?? "").isEmpty
    default: return true
    }
  }

  /// The filter this preset sets. Releases and installs is exactly the set the badge counts:
  /// `notable` alone, with no kinds or categories.
  public var filter: AuditFilter {
    switch self {
    case .actions: AuditFilter(hideRoutine: true)
    case .all: AuditFilter()
    case .security:
      AuditFilter(
        kinds: [
          AuditKind.sandbox, AuditKind.access, AuditKind.config, AuditKind.audit,
          AuditKind.approval,
        ])
    case .notifications: AuditFilter(kinds: [AuditKind.notification])
    case .releasesAndInstalls: AuditFilter(notable: true)
    case .agents: AuditFilter(kinds: [AuditKind.agent, AuditKind.harness])
    case .mail: AuditFilter(kinds: [AuditKind.mail])
    case .nanoagents: AuditFilter(kinds: [AuditKind.nano])
    }
  }

  /// The preset's words, as the bar shows it.
  public var title: String {
    switch self {
    case .actions: "Actions"
    case .all: "All"
    case .security: "Security"
    case .notifications: "Notifications"
    case .releasesAndInstalls: "Releases and installs"
    case .agents: "Agents"
    case .mail: "Mail"
    case .nanoagents: "Nanoagents"
    }
  }

  /// The preset whose filter is exactly `filter`, else nil (the bar was set by hand).
  public static func matching(_ filter: AuditFilter) -> AuditPreset? {
    allCases.first { $0.filter == filter }
  }
}

// MARK: Notifications

/// What became of an ask, in the words the trail shows: "Approved on the iPhone · 2m",
/// "Declined on the Mac", "Answered on the Mac", "Dismissed, then approved", "Not answered",
/// "Waiting".
public struct AuditNotificationOutcome: Equatable, Sendable {
  public enum State: Equatable, Sendable {
    /// The ask is open.
    case waiting
    /// A reply reached it.
    case answered
    /// It ended with no reply (the turn was stopped, the agent ended or restarted, or the mail
    /// was released).
    case notAnswered
    /// Not an ask's (a banner for mail, a failed push with no ask), or its start was trimmed
    /// and its end is not held: no outcome to show.
    case none
  }

  /// The answer an `approval` entry gave, when one is joined.
  public enum Answer: Equatable, Sendable {
    case approved
    case declined
  }

  public var state: State
  public var answer: Answer?
  /// The label of the choice the last approval was answered with ("No"), nil without one.
  public var choice: String?
  /// Where it was answered, as a phrase (`on the iPhone`, `on the Mac`, `in the terminal`).
  public var place: String?
  /// How long it waited, when the `ended` entry says.
  public var waited: TimeInterval?
  /// A device dismissed it first.
  public var dismissedFirst: Bool

  /// The outcome's words; empty for `.none`.
  public var text: String {
    switch state {
    case .none:
      return ""
    case .waiting:
      return dismissedFirst ? "Dismissed, waiting" : "Waiting"
    case .notAnswered:
      return dismissedFirst ? "Dismissed, not answered" : "Not answered"
    case .answered:
      var verb =
        if let choice {
          "Answered " + choice
        } else {
          switch answer {
          case .approved?: "Approved"
          case .declined?: "Declined"
          case nil: "Answered"
          }
        }
      if dismissedFirst { verb = "Dismissed, then " + verb.lowercased() }
      if let place { verb += " " + place }
      if let waited { verb += " · " + Self.duration(waited) }
      return verb
    }
  }

  /// A wait in the fewest words: `45s`, `2m`, `1h 5m`.
  public static func duration(_ seconds: TimeInterval) -> String {
    let total = max(0, Int(seconds.rounded()))
    if total < 60 { return "\(total)s" }
    let minutes = total / 60
    if minutes < 60 { return "\(minutes)m" }
    let rest = minutes % 60
    return rest == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(rest)m"
  }
}

/// One ask's notification entries, folded: the `asked` entry, where it was shown, the
/// `dismissed` and `push-failed` entries, the `approval` that answered it, and its `ended`.
/// Or a `shown` of its own (mail waiting, a "couldn't answer" note), which has no ask.
///
/// An ask's entries share its key: the conversation and the ask for an agent, the session kind
/// `mover` and the ask `held` for Macromail. The same key can recur (Macromail's `held`), so
/// each `asked` starts a new notification and later entries of the key go to the latest.
public struct AuditNotification: Equatable, Sendable {
  /// The entry the row stands on: the `asked`, else (its start trimmed or not held) the
  /// oldest entry of the ask, or the `shown` that is a notification of its own.
  public var anchor: AuditEntry
  public var asked: AuditEntry?
  /// The `shown` entries, oldest first.
  public var shown: [AuditEntry] = []
  public var dismissed: [AuditEntry] = []
  public var pushFailed: [AuditEntry] = []
  /// The `approval`s that answered it (same ask), oldest first.
  public var approvals: [AuditEntry] = []
  /// The latest `ended`.
  public var ended: AuditEntry?
  /// Entries of the kind with an event this build doesn't know, kept so none is lost.
  public var others: [AuditEntry] = []
  /// The seq of the `tool-call` the ask was for, when it is held and `call_id` joins them.
  public var toolCall: Int?

  init(anchor: AuditEntry) { self.anchor = anchor }

  /// Every entry of it, oldest first.
  public var entries: [AuditEntry] {
    var all = (asked.map { [$0] } ?? []) + shown + dismissed + pushFailed + approvals + others
    if let ended { all.append(ended) }
    return all.sorted { $0.seq < $1.seq }
  }

  /// The `call_id` the ask carries (its own, else an approval's).
  public var callID: String? {
    asked?.callID ?? approvals.compactMap(\.callID).first
  }

  /// `approval`, `question` or `held`, as the entries say.
  public var askKind: String? {
    asked?.askKind ?? ended?.askKind ?? dismissed.first?.askKind
  }

  /// The words the row opens with: the ask's kind and what it was about, or a `shown`'s title.
  public var headline: String {
    if let asked {
      let what =
        switch askKind {
        case "approval"?: "Approval"
        case "question"?: "Question"
        case "held"?: "Mail held"
        default: "Notification"
        }
      let about = asked.subject ?? asked.fields["text"]?.string ?? ""
      return about.isEmpty ? what : "\(what): \(about)"
    }
    if let title = shown.first?.fields["title"]?.string, !title.isEmpty { return title }
    switch anchor.event {
    case AuditNotificationEvent.pushFailed?: return "Push failed"
    case AuditNotificationEvent.ended?: return "Ask ended"
    default: return "Notification"
    }
  }

  /// A second line: the alert's text, or a `shown`'s body; nil when there is none.
  public var detail: String? {
    let text =
      asked?.fields["text"]?.string ?? shown.first?.fields["body"]?.string
    return text.flatMap { $0.isEmpty ? nil : $0 }
  }

  /// Where it was shown, one line each: the push, an ask raised while the human was
  /// watching (nothing went out), a banner on the Mac or the iPhone, a push that failed.
  public var deliveries: [String] {
    var lines: [String] = []
    if let asked {
      if let pushed = asked.fields["pushed"]?.int, pushed > 0 {
        lines.append("Pushed to \(pushed) \(pushed == 1 ? "phone" : "phones")")
      } else if asked.fields["on_screen"]?.bool == true {
        lines.append("On screen, not notified")
      } else if asked.fields["pushed"]?.int == 0 {
        lines.append("Not pushed")
      }
    }
    for entry in shown {
      lines.append("Shown on the \(Self.client(entry.fields["client"]?.string))")
    }
    for entry in pushFailed {
      let why = entry.fields["why"]?.string ?? "refused"
      let gone = entry.fields["gone"]?.bool == true ? " (device gone)" : ""
      lines.append("Push failed: \(why)\(gone)")
    }
    return lines
  }

  /// "Asked (on screen)": the ask raised with nothing pushed because the human was watching.
  public var wasOnScreen: Bool {
    guard let asked else { return false }
    return asked.fields["pushed"]?.int == 0 && asked.fields["on_screen"]?.bool == true
  }

  public var outcome: AuditNotificationOutcome {
    let approval = approvals.last
    let answer: AuditNotificationOutcome.Answer?
    switch approval?.answer {
    case "approved"?: answer = .approved
    case "declined"?: answer = .declined
    default: answer = nil
    }
    let state: AuditNotificationOutcome.State
    if let ended {
      state = ended.fields["outcome"]?.string == "withdrawn" ? .notAnswered : .answered
    } else if approval != nil {
      state = .answered
    } else if asked != nil {
      state = .waiting
    } else {
      state = .none
    }
    var place: String?
    var waited: TimeInterval?
    if state == .answered {
      place = Self.place(where: ended?.fields["where"]?.string, via: approval?.via)
      waited = ended?.fields["waited_ms"]?.int.map { Double($0) / 1000 }
    }
    return AuditNotificationOutcome(
      state: state, answer: state == .answered ? answer : nil,
      choice: state == .answered ? approval?.choice.map(ApprovalChoices.label(forID:)) : nil,
      place: place, waited: waited, dismissedFirst: !dismissed.isEmpty)
  }

  private static func client(_ name: String?) -> String {
    name == "phone" ? "iPhone" : "Mac"
  }

  /// `ended`'s `where` (`mac` or `phone`), else how an approval says it was answered.
  private static func place(where place: String?, via: String?) -> String? {
    switch place {
    case "mac"?: return "on the Mac"
    case "phone"?: return "on the iPhone"
    default: break
    }
    switch via {
    case "mac-transcript"?: return "on the Mac"
    case "phone"?, "notification"?: return "on the iPhone"
    case "watch"?: return "on the Apple Watch"
    case "terminal"?: return "in the terminal"
    default: return nil
    }
  }
}

// MARK: The remembered shells

/// A `harness` `shells-resumed` or `shells-dropped` entry (fx-microprotocol 8.4.0): an agent's
/// remembered shells were started again, or dropped. One entry per agent; neither is routine.
public struct AuditShells: Equatable, Sendable {
  public struct Shell: Equatable, Sendable {
    public var label: String
    public var command: String

    public init(label: String, command: String) {
      self.label = label
      self.command = command
    }
  }

  /// `true` for `shells-dropped`, `false` for `shells-resumed`.
  public var dropped: Bool
  /// The agent's address, else its stamp.
  public var agent: String
  public var shells: [Shell]

  init?(_ entry: AuditEntry) {
    guard entry.kind == AuditKind.harness,
      entry.event == "shells-resumed" || entry.event == "shells-dropped"
    else { return nil }
    dropped = entry.event == "shells-dropped"
    agent = entry.fields["agent"]?.string ?? ""
    if case .array(let values)? = entry.fields["shells"] {
      shells = values.compactMap { value in
        guard case .object(let fields) = value else { return nil }
        return Shell(
          label: fields["label"]?.string ?? "", command: fields["command"]?.string ?? "")
      }
    } else {
      shells = []
    }
  }

  /// The row's words: "Shells resumed for arch/engineer: build, tests" (or "dropped").
  public var summary: String {
    let names = shells.map(\.label).filter { !$0.isEmpty }.joined(separator: ", ")
    let who = agent.isEmpty ? "" : " for \(agent)"
    let head = (dropped ? "Shells dropped" : "Shells resumed") + who
    return names.isEmpty ? head : "\(head): \(names)"
  }
}

// MARK: The resume queue

/// A `harness` `resume-queue` entry: what the resume queue did after a relaunch.
public struct AuditResumeQueue: Equatable, Sendable {
  public struct Item: Equatable, Sendable {
    public var agent: String
    public var reason: String
    public var detail: String

    public init(agent: String, reason: String, detail: String) {
      self.agent = agent
      self.reason = reason
      self.detail = detail
    }
  }

  public var mode: String?
  /// The addresses resumed (empty when the entry gave only a count).
  public var resumed: [String]
  public var held: [Item]
  public var skipped: [Item]
  public var failed: [Item]
  /// How many of each: the list's length, or the count when the entry carried an integer in
  /// place of the list (mitp 5.19.0's fixture did; the decoder still takes both).
  public var resumedCount: Int
  public var heldCount: Int
  public var skippedCount: Int
  public var failedCount: Int

  init?(_ entry: AuditEntry) {
    guard entry.kind == AuditKind.harness, entry.event == "resume-queue" else { return nil }
    func items(_ key: String) -> [Item] {
      guard case .array(let values)? = entry.fields[key] else { return [] }
      return values.compactMap { value in
        guard case .object(let fields) = value else { return nil }
        return Item(
          agent: fields["agent"]?.string ?? "", reason: fields["reason"]?.string ?? "",
          detail: fields["detail"]?.string ?? "")
      }
    }
    /// A list's length, or an integer given in its place.
    func count(_ key: String) -> Int {
      switch entry.fields[key] {
      case .array(let values)?: values.count
      case .int(let number)?: max(0, number)
      default: 0
      }
    }
    mode = entry.fields["mode"]?.string
    if case .array(let values)? = entry.fields["resumed"] {
      resumed = values.compactMap(\.string)
    } else {
      resumed = []
    }
    held = items("held")
    skipped = items("skipped")
    failed = items("failed")
    resumedCount = count("resumed")
    heldCount = count("held")
    skippedCount = count("skipped")
    failedCount = count("failed")
  }

  /// "Resumed 3 agents after a relaunch".
  public var headline: String {
    switch resumedCount {
    case 0: "Resumed no agents after a relaunch"
    case 1: "Resumed 1 agent after a relaunch"
    default: "Resumed \(resumedCount) agents after a relaunch"
    }
  }

  /// Whether anything was held, skipped or failed (folded under the row).
  public var hasProblems: Bool { heldCount + skippedCount + failedCount > 0 }
}

// MARK: Rows

/// One row of the trail: an entry, with what the view folds under it.
///
/// - a `tool-call` carries the `script-run` its script wrote (the same `call_id`), the
///   approvals that let it run, and the seq of the notification row raised for it (the bell)
/// - a notification row (`notification` set) stands on an ask's `asked` entry, with the rest
///   of the ask's entries and its approval folded into it
/// - a `harness` `resume-queue` carries what it did (`resumeQueue`)
/// - a `sandbox` denial is folded under its `tool-call` (`sandboxDenials`), else a row of its own
/// - a push or banner for an alert, a crash or a script (`alerts`) is folded under the row of the
///   entry it is about, else a row of its own
/// - the `nano` entries of one answer (the same conversation id and answer number) are one row
///   (`nanoAnswer`), standing on the oldest held; a `dropped` is a row of its own
/// - an entry with nothing to join (a `script-run` or an approval whose call isn't among the
///   entries held, an `agent`, a `mail`) is a row of its own
public struct AuditTrailRow: Identifiable, Equatable, Sendable {
  /// The entry the row stands on.
  public let entry: AuditEntry
  /// The `script-run` entries of this `tool-call`, oldest first.
  public var scriptRuns: [AuditEntry] = []
  /// The approvals that let this `tool-call` through, oldest first.
  public var approvals: [AuditEntry] = []
  /// Why a folded `script-run` doesn't look like its `tool-call`'s: another conversation, or
  /// another script than the call ran. Nil when they agree.
  public var mismatch: String?
  /// A notification row's ask.
  public var notification: AuditNotification?
  /// The row id of the notification raised for this `tool-call`.
  public var notifiedBy: Int?
  /// A `resume-queue` row's report.
  public var resumeQueue: AuditResumeQueue?
  /// A `shells-resumed` or `shells-dropped` row's report.
  public var shells: AuditShells?
  /// A nanoagent answer's row (kind `nano`): the prompt, the tool calls, the push question and
  /// the notification of one answer, folded into the row that stands on its oldest entry.
  public var nanoAnswer: AuditNanoAnswer?
  /// A `dropped` nano entry's row: entries the phone lost before this Mac got them.
  public var nanoDropped: AuditNanoDropped?
  /// The `sandbox` denials of this `tool-call` (the same `call_id`, in its conversation),
  /// oldest first. One with no call held is a row of its own.
  public var sandboxDenials: [AuditEntry] = []
  /// The push or banner entries about this row's entry (an `alerted`, or a `shown` of `what`
  /// `alert`; `about` names it), oldest first. One whose entry isn't held is a row of its own.
  public var alerts: [AuditEntry] = []

  /// Whether the row is an alert, or holds one (a fence denial folded under its call): drawn
  /// in red.
  public var isAlert: Bool { entry.isAlert || sandboxDenials.contains { $0.isAlert } }

  public var id: Int { entry.seq }

  public init(entry: AuditEntry) { self.entry = entry }
}

/// The trail's rows, from the entries held: one folding for both apps.
public enum AuditTrailRows {
  /// The entries held (any order) as rows, newest first.
  ///
  /// - a `script-run` whose `tool-call` is held (same `call_id`) is folded under it; the join
  ///   is by `call_id` alone, so a run recorded in another conversation is folded and flagged
  ///   (`mismatch`); the `run_id` is not used, so a run without one folds the same
  /// - an approval joins its `tool-call` by `call_id` within its conversation when it has one
  ///   (and is a row of its own when that call isn't held); with none, it sits beside the next `tool-call` of the same
  ///   conversation and tool whose span holds the approval's time (`at - duration_ms`, less a
  ///   second for `at`'s whole seconds, to `at`), a guess that older writers leave to make
  /// - the entries of an ask (`notification` entries sharing the ask's key, and the approval
  ///   that carries its `ask`) fold into one notification row; one whose `asked` isn't held
  ///   (trimmed, or paged out) is a row of its own, on its oldest entry
  /// - a `shown` with no ask (mail waiting, a "couldn't answer" note) and a `push-failed`
  ///   with none are notification rows of their own
  /// - a `sandbox` denial joins its `tool-call` by `call_id` within its conversation; an
  ///   `alerted` (or a `shown` of `what` `alert`) folds under the row of the entry its `about`
  ///   names, when that entry is held
  /// - routine entries (`AuditEntry.isRoutine`) are not left out here: a view that hides them
  ///   does it first (`AuditSession.visibleEntries`), so a `script-run` whose `tool-call` is
  ///   hidden is a row of its own
  /// - the `nano` entries of one answer (prompt, tool calls, push question, notification,
  ///   answer) fold into one row on the oldest of them; a `dropped` is a row of its own
  /// - anything else whose partner isn't held is a row of its own
  public static func rows(_ entries: [AuditEntry]) -> [AuditTrailRow] {
    let sorted = entries.sorted { $0.seq > $1.seq }
    let oldestFirst = Array(sorted.reversed())

    var rows: [Int: AuditTrailRow] = [:]  // tool-calls, by seq
    var callsByID: [String: Int] = [:]
    // A call id is only unique within a conversation (a micro-core provider can make `call_0`),
    // so approvals and bells join on both.
    var callsInConversation: [String: Int] = [:]
    for entry in sorted where entry.kind == AuditKind.toolCall {
      rows[entry.seq] = AuditTrailRow(entry: entry)
      guard let id = entry.callID, !id.isEmpty else { continue }
      if callsByID[id] == nil { callsByID[id] = entry.seq }
      let key = callKey(id, conversation: entry.conversation)
      if callsInConversation[key] == nil { callsInConversation[key] = entry.seq }
    }
    let calls = oldestFirst.filter { $0.kind == AuditKind.toolCall }

    // The asks.
    var notifications: [Int: AuditNotification] = [:]  // by anchor seq
    var approvalsInAsks = Set<Int>()
    var hidden = Set<Int>()
    var current: [String: Int] = [:]  // an ask's key -> its anchor's seq
    var anchorOf: [Int: Int] = [:]  // a notification entry's seq -> its anchor's seq
    for entry in oldestFirst {
      if entry.kind == AuditKind.approval {
        guard let key = askKey(entry), let anchor = current[key] else { continue }
        notifications[anchor]?.approvals.append(entry)
        approvalsInAsks.insert(entry.seq)
        continue
      }
      guard entry.kind == AuditKind.notification, !entry.isAlertNotification else { continue }
      let key = askKey(entry)
      if entry.event == AuditNotificationEvent.asked, let key {
        var note = AuditNotification(anchor: entry)
        note.asked = entry
        notifications[entry.seq] = note
        current[key] = entry.seq
        anchorOf[entry.seq] = entry.seq
        continue
      }
      let anchor: Int
      if let key, let held = current[key] {
        anchor = held
      } else {
        anchor = entry.seq
        notifications[anchor] = AuditNotification(anchor: entry)
        if let key { current[key] = anchor }
      }
      anchorOf[entry.seq] = anchor
      switch entry.event {
      case AuditNotificationEvent.asked?: notifications[anchor]?.asked = entry
      case AuditNotificationEvent.shown?: notifications[anchor]?.shown.append(entry)
      case AuditNotificationEvent.dismissed?: notifications[anchor]?.dismissed.append(entry)
      case AuditNotificationEvent.pushFailed?: notifications[anchor]?.pushFailed.append(entry)
      case AuditNotificationEvent.ended?: notifications[anchor]?.ended = entry
      default: notifications[anchor]?.others.append(entry)
      }
    }
    for (seq, anchor) in anchorOf where seq != anchor { hidden.insert(seq) }
    hidden.formUnion(approvalsInAsks)

    // Each ask joins the `tool-call` it was for, and that call knows its bell.
    // Oldest first, so when two asks join one call the newest is its bell.
    for anchor in notifications.keys.sorted() {
      guard let note = notifications[anchor], let id = note.callID, !id.isEmpty,
        let seq = callsInConversation[callKey(id, conversation: note.anchor.conversation)]
      else { continue }
      notifications[anchor]?.toolCall = seq
      rows[seq]?.notifiedBy = anchor
    }

    // The script runs, the sandbox denials and the approvals under their calls.
    var foldedInto: [Int: Int] = anchorOf.filter { $0.key != $0.value }  // an entry's seq -> its row's
    for entry in sorted {
      switch entry.kind {
      case AuditKind.scriptRun:
        guard let id = entry.callID, let seq = callsByID[id], var row = rows[seq] else { continue }
        row.scriptRuns.append(entry)
        if row.mismatch == nil { row.mismatch = mismatch(call: row.entry, run: entry) }
        rows[seq] = row
        hidden.insert(entry.seq)
        foldedInto[entry.seq] = seq
      case AuditKind.sandbox:
        guard let id = entry.callID, !id.isEmpty,
          let seq = callsInConversation[callKey(id, conversation: entry.conversation)],
          var row = rows[seq]
        else { continue }
        row.sandboxDenials.append(entry)
        rows[seq] = row
        hidden.insert(entry.seq)
        foldedInto[entry.seq] = seq
      case AuditKind.approval:
        let target: AuditEntry?
        if let id = entry.callID, !id.isEmpty {
          target = callsInConversation[callKey(id, conversation: entry.conversation)]
            .flatMap { rows[$0]?.entry }
        } else {
          let tool = entry.subject.map(normalised)
          let next = calls.first { $0.seq > entry.seq && $0.conversation == entry.conversation }
          target = next.flatMap {
            tool != nil && $0.tool.map(normalised) == tool && within(entry, span: $0) ? $0 : nil
          }
        }
        guard let call = target, var row = rows[call.seq] else { continue }
        row.approvals.append(entry)
        rows[call.seq] = row
        hidden.insert(entry.seq)
        foldedInto[entry.seq] = call.seq
      default:
        continue
      }
    }
    for (seq, var row) in rows {
      // The scripts, denials and approvals were gathered newest first.
      row.scriptRuns.reverse()
      row.sandboxDenials.reverse()
      row.approvals.reverse()
      rows[seq] = row
    }

    // The pushes and banners for an entry, under that entry's row (or the row it is folded in).
    let heldSeqs = Set(sorted.map(\.seq))
    var alertsAbout: [Int: [AuditEntry]] = [:]
    for entry in oldestFirst where entry.isAlertNotification {
      guard let about = entry.about, heldSeqs.contains(about), about != entry.seq else { continue }
      alertsAbout[foldedInto[about] ?? about, default: []].append(entry)
      hidden.insert(entry.seq)
    }
    func withAlerts(_ row: AuditTrailRow) -> AuditTrailRow {
      var row = row
      row.alerts = alertsAbout[row.entry.seq] ?? []
      return row
    }

    let nano = AuditNanoFolding.fold(oldestFirst)
    return sorted.compactMap { entry in
      if let row = rows[entry.seq] { return withAlerts(row) }
      if let note = notifications[entry.seq] {
        var row = AuditTrailRow(entry: note.anchor)
        row.notification = note
        return withAlerts(row)
      }
      if let answer = nano.answers[entry.seq] {
        var row = AuditTrailRow(entry: entry)
        row.nanoAnswer = answer
        return withAlerts(row)
      }
      if let dropped = nano.dropped[entry.seq] {
        var row = AuditTrailRow(entry: entry)
        row.nanoDropped = dropped
        return withAlerts(row)
      }
      if nano.hidden.contains(entry.seq) { return nil }
      if hidden.contains(entry.seq) { return nil }
      var row = AuditTrailRow(entry: entry)
      row.resumeQueue = AuditResumeQueue(entry)
      row.shells = AuditShells(entry)
      return withAlerts(row)
    }
  }

  private static func callKey(_ id: String, conversation: String?) -> String {
    "\(conversation ?? "")\u{1}\(id)"
  }

  /// An ask's key: its conversation (or the session kind `mover`, which has none) and its
  /// ask. Nil for an entry with no ask.
  static func askKey(_ entry: AuditEntry) -> String? {
    guard let ask = entry.ask else { return nil }
    // An `ended`, `dismissed` or `push-failed` of held mail has `ask_kind` `held` and no
    // `session_kind`, and the same key as its `asked`.
    if entry.sessionKind == "mover" || entry.askKind == "held" { return "mover||\(ask)" }
    // An agent's ask with no conversation has no key (as in mitp's `ask_key`), so two such
    // entries of different agents never fold together.
    guard let conversation = entry.conversation else { return nil }
    return "agent|\(conversation)|\(ask)"
  }

  /// Whether the approval's time falls inside the call's span: from its start (`at` less
  /// `duration_ms`, and a second's slack, since `at` has whole seconds) to its `at`. An
  /// entry without a time to read is never inside.
  public static func within(_ approval: AuditEntry, span call: AuditEntry) -> Bool {
    guard let at = approval.date, let end = call.date else { return false }
    let duration = Double(call.durationMs ?? 0) / 1000
    return at >= end.addingTimeInterval(-duration - 1) && at <= end
  }

  /// Why a `script-run` doesn't look like the `tool-call` it names: nil when it does.
  public static func mismatch(call: AuditEntry, run: AuditEntry) -> String? {
    if call.conversation != run.conversation {
      return
        "The script run names this call, but was recorded in another conversation (\(run.conversation ?? "none"))."
    }
    if let ran = run.fields["script"]?.string, let called = scriptName(of: call), ran != called {
      return "The script run names this call, but ran “\(ran)”, not “\(called)”."
    }
    return nil
  }

  /// The curated script a `tool-call` ran: the `name` argument of a `run-*-script` call,
  /// else the tool's own name (a script is its own tool); without an `-unsandboxed` suffix.
  public static func scriptName(of call: AuditEntry) -> String? {
    guard let tool = call.tool.map(normalised) else { return nil }
    let bare = tool.hasSuffix("-unsandboxed") ? String(tool.dropLast("-unsandboxed".count)) : tool
    if ["run-safe-script", "run-unsafe-script", "run-reported-script"].contains(bare) {
      if case .object(let args) = call.args { return args["name"]?.string }
      return nil
    }
    return bare
  }

  /// A tool's name without an MCP prefix (`mcp__mica__git-push` is `git-push`).
  public static func normalised(_ tool: String) -> String {
    guard tool.hasPrefix("mcp__") else { return tool }
    let rest = tool.dropFirst("mcp__".count)
    guard let split = rest.range(of: "__") else { return tool }
    return String(rest[split.upperBound...])
  }
}
