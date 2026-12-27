import Foundation
import MacsSharedCore

// What a front end shows from a `ResumeSnapshot`, once, for the Mac and the phone: the
// strip's words, each entry's reason in plain words, which buttons are on, when the strip
// goes, and the notifications. All pure: a window's `ResumeQueue` holds the snapshot and
// asks these, and a test asks them with no UI. The wording is arch's design
// (`docs/resume-after-relaunch-design.md`, "The Mac and the phone").

extension ResumeHoldReason {
  /// Whether a plain `resume-go` (the "Resume now" button) clears this hold: only `ask`
  /// does. The other holds clear themselves, or wait for the user to open the entry (below).
  public var clearedByResumeNow: Bool { self == .ask }

  /// Whether a `resume-go` naming the entry is worth offering ("Start this one"): every hold
  /// but `linked-folder`, which mitp gives no `resume-go` escape (a named go would be held
  /// again). A named go starts a row held for the heat, the pacer or a full window too
  /// (104536).
  public var canStartAlone: Bool { self != .linkedFolder }

  /// A few words, for a notification: "its microspace is full".
  public var shortWords: String {
    switch self {
    case .ask: "waiting for you"
    case .rejected: "the usage limit is reached"
    case .load: "the machine is busy"
    case .cap: "its microspace is full"
    case .credit: "it is out of credit"
    case .age: "its last work was too long ago"
    case .crashLoop: "it was cut off twice running"
    case .locked: "another process has its conversation open"
    case .linkedFolder: "a folder on its mail's way is a link"
    case .pacer: "the pacer has no slot free"
    case .other: "held"
    }
  }
}

/// Which buttons of the strip are on. The strip's own: Pause, Resume now and Skip all. A
/// window ANDs them with being connected (`ResumeQueue` does).
public struct ResumeControls: Equatable, Sendable {
  /// "Pause": the queue is running and something is waiting to start.
  public var pause: Bool
  /// "Resume now": the queue is paused, or held by `ask`, or a limited entry is held (a bare
  /// `resume-go` is Try now for each, fx-microprotocol 6.6.0); the only queue holds a plain
  /// `resume-go` clears.
  public var resumeNow: Bool
  /// "Skip all": something is still queued or held.
  public var skipAll: Bool
  /// "Start all": a `resume-go` with `all` would change something: the queue is paused or
  /// held for `ask` or `rejected`, or an entry is held for `age`, `crash-loop`, `credit` or
  /// `other`, or is a held limited one. Off when only the heat, the pacer, the cap or a lock
  /// holds, so each click is seen to do something. The window also needs the feature
  /// (`ResumeQueue.canStartAll`).
  public var startAll: Bool

  public init(pause: Bool, resumeNow: Bool, skipAll: Bool, startAll: Bool = false) {
    self.pause = pause
    self.resumeNow = resumeNow
    self.skipAll = skipAll
    self.startAll = startAll
  }

  public static let pauseTitle = "Pause"
  public static let startAllTitle = "Start all"
  public static let resumeNowTitle = "Resume now"
  public static let skipAllTitle = "Skip all"
}

/// Which buttons of one row are on.
public struct ResumeEntryControls: Equatable, Sendable {
  /// "Skip": the entry is queued or held.
  public var skip: Bool
  /// "Start this one": the entry is held for a reason a targeted `resume-go` can clear.
  public var startNow: Bool

  public init(skip: Bool, startNow: Bool) {
    self.skip = skip
    self.startNow = startNow
  }

  public static let skipTitle = "Skip"
  public static let startNowTitle = "Start this one"
  /// The same button on a limited entry (fx-microprotocol 6.6.0): try the cut turn again now,
  /// after a top-up or before the window's reset.
  public static let tryNowTitle = "Try now"

  /// The title of the start button for `entry`: "Try now" for a limited one, else "Start this one".
  public static func startTitle(for entry: ResumeEntry) -> String {
    entry.why == .limited ? tryNowTitle : startNowTitle
  }
}

/// Something worth telling the user about: an entry held, skipped or failed, or the queue
/// held. Not a resumed queue, which is not news.
public struct ResumeNotice: Equatable, Sendable {
  public enum Kind: Equatable, Sendable { case held, skipped, failed, queueHeld }

  public var kind: Kind
  /// The entry (`ResumeEntry.id`), for all but `queueHeld`.
  public var entryID: String?
  public var text: String

  public init(kind: Kind, entryID: String?, text: String) {
    self.kind = kind
    self.entryID = entryID
    self.text = text
  }

  /// The notification's title.
  public static let title = "Resumer"
}

extension ResumeSnapshot {
  /// Whether the strip is shown: any entry is listed. The empty snapshot (nothing to
  /// resume, or the queue is done) drops it.
  public var showsStrip: Bool { !entries.isEmpty }

  /// How many entries are in `state`.
  public func count(_ state: ResumeEntryState) -> Int { entries.filter { $0.state == state }.count }

  /// The strip's words: "Resuming: 2 running, 3 queued, 1 held". A part with none is left
  /// out; skipped and failed entries are added when there are any.
  public var stripText: String {
    let parts = [
      (count(.starting), "running"), (count(.queued), "queued"), (count(.held), "held"),
      (count(.skipped), "skipped"), (count(.failed), "failed"),
    ].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
    return parts.isEmpty ? "Resuming: nothing more to start" : "Resuming: " + parts.joined(separator: ", ")
  }

  /// The queue's own state in words, for beside the strip; nil when it is simply running.
  /// `now` and `timeZone` shape the time a usage hold ends.
  public func queueNote(now: Date = Date(), timeZone: TimeZone = .current) -> String? {
    switch state {
    case .running:
      switch pace {
      case .single?: return "Starting one at a time to keep to the usage pace"
      case .paced?: return "Starting a few at a time to keep to the usage pace"
      case .other?, nil: return nil
      }
    case .paused:
      return "Paused: nothing new starts"
    case .held:
      switch reason ?? .other {
      case .ask: return "Waiting for you to press \(ResumeControls.resumeNowTitle)"
      case .rejected:
        guard let resetsAt else { return "Held until the usage limit resets" }
        let time = Self.timeText(epoch: resetsAt, now: now, timeZone: timeZone)
        return "Held until the usage limit resets, at \(time)"
      case .load: return "Held while the machine is busy"
      case .pacer: return "Held until the pacer frees a slot. \(ResumeEntryControls.startNowTitle) starts an agent now."
      default: return "Held"
      }
    case .unknown:
      return nil
    }
  }

  /// One entry's state in plain words, for its row: why it waits, and what the buttons would
  /// and wouldn't do about it.
  public func words(for entry: ResumeEntry, now: Date = Date(), timeZone: TimeZone = .current)
    -> String
  {
    switch entry.state {
    case .queued: return "Waiting its turn" + Self.shellsWords(entry)
    case .starting: return "Starting" + Self.shellsWords(entry)
    case .skipped: return "Skipped: not resumed"
    case .failed:
      guard let detail = entry.detail, !detail.isEmpty else { return "Couldn't start" }
      return "Couldn't start: \(detail)"
    case .unknown: return "Waiting"
    case .held: break
    }
    let go = ResumeControls.resumeNowTitle
    let all = ResumeControls.startAllTitle
    let this = ResumeEntryControls.startTitle(for: entry)
    switch entry.reason ?? .other {
    case .ask:
      return "Waiting for you. \(go) or \(all) starts it."
    case .rejected:
      let until =
        (entry.resetsAt ?? resetsAt).map {
          ", at " + Self.timeText(epoch: $0, now: now, timeZone: timeZone)
        } ?? ""
      let limit = entry.account.flatMap { $0.isEmpty ? nil : " (\(ClaudeAccountName.shown($0)))" } ?? ""
      if entry.why == .limited {
        return "Held until the usage limit\(limit) resets\(until). \(this) or \(all) tries it now, if a top-up lifted it."
      }
      return "Held until the usage limit\(limit) resets\(until). \(this) or \(all) starts it now; \(go) won't."
    case .credit:
      return "Held: out of credit. It doesn't lift by itself: top up, then \(this) or \(all) tries it."
    case .load:
      return "Held while the machine is busy. \(this) starts it now; \(all) waits for it to cool; \(go) won't."
    case .cap:
      return
        "Held: its microspace already has as many agents as it allows. It starts when there is room, or \(this) starts it now. \(go) won't."
    case .age:
      return
        "Held: its last work was too long ago to resume by itself. \(this) or \(all) starts it; \(go) won't."
    case .crashLoop:
      return
        "Held: it was cut off twice running without finishing a turn. \(this) or \(all) starts it; \(go) won't."
    case .locked:
      return
        "Another process has its conversation open, so it may be running there. It leaves the list by itself; \(this) clears it now."
    case .linkedFolder:
      return
        "Held: a folder on the way to its mail is a link, which Macromail won't follow. It starts when the link is gone."
    case .pacer:
      return "Held until the pacer frees a slot. \(this) starts it now; \(all) waits for a slot; \(go) won't."
    case .other:
      return "Held. \(this) or \(all) starts it; \(go) may not."
    }
  }

  /// Which of the strip's buttons are on.
  public var controls: ResumeControls {
    ResumeControls(
      pause: state == .running && entries.contains { $0.state == .queued },
      resumeNow: state == .paused || (state == .held && reason == .ask)
        || entries.contains { $0.why == .limited && $0.state == .held },
      skipAll: entries.contains { $0.state == .queued || $0.state == .held },
      startAll: state == .paused
        || (state == .held && (reason == .ask || reason == .rejected))
        || entries.contains { entry in
          guard entry.state == .held else { return false }
          if entry.why == .limited { return true }
          switch entry.reason ?? .other {
          case .age, .crashLoop, .credit, .other: return true
          default: return false
          }
        })
  }

  /// Which of a row's buttons are on.
  public func controls(for entry: ResumeEntry) -> ResumeEntryControls {
    ResumeEntryControls(
      skip: entry.state == .queued || entry.state == .held,
      startNow: (entry.state == .queued || entry.state == .held)
        && (entry.state == .queued || (entry.reason ?? .other).canStartAlone))
  }

  /// What to tell the user, going from `previous` (nil: the first snapshot this front end has
  /// seen) to this snapshot: each entry newly held, skipped or failed, and the queue newly
  /// held. While the queue is held, an entry held for the queue's own reason is left out (the
  /// queue's notice covers it); one held for its own reason (`cap`, `age`, ...) is kept. A
  /// first snapshot reports what is already held or failed, not skipped (that was the user's
  /// own doing). Nothing for an unchanged snapshot, so a repeat tells nothing twice.
  public func notices(
    since previous: ResumeSnapshot?, now: Date = Date(), timeZone: TimeZone = .current
  ) -> [ResumeNotice] {
    var result: [ResumeNotice] = []
    if state == .held, previous?.state != .held || previous?.reason != reason,
      let note = queueNote(now: now, timeZone: timeZone)
    {
      result.append(ResumeNotice(kind: .queueHeld, entryID: nil, text: "Resuming: " + note))
    }
    let before = Dictionary(
      (previous?.entries ?? []).map { ($0.id, $0.state) }, uniquingKeysWith: { first, _ in first })
    for entry in entries {
      let was = before[entry.id]
      guard was != entry.state else { continue }
      let name = entry.displayName
      switch entry.state {
      case .held:
        // A held queue's own notice covers the entries held for its reason.
        if state == .held, entry.reason == reason { continue }
        let why = (entry.reason ?? .other).shortWords
        result.append(ResumeNotice(kind: .held, entryID: entry.id, text: "\(name) is held: \(why)"))
      case .skipped where previous != nil:
        result.append(ResumeNotice(kind: .skipped, entryID: entry.id, text: "\(name) was skipped"))
      case .failed:
        let detail = entry.detail.flatMap { $0.isEmpty ? nil : ": " + $0 } ?? ""
        result.append(
          ResumeNotice(kind: .failed, entryID: entry.id, text: "\(name) didn't start\(detail)"))
      default:
        break
      }
    }
    return result
  }

  /// What an entry's shells add to its words (mitp 8.4.0): ", with its shells: build, tests";
  /// empty for an entry with none.
  static func shellsWords(_ entry: ResumeEntry) -> String {
    entry.shells.isEmpty ? "" : ", with its shells: " + entry.shells.joined(separator: ", ")
  }

  /// `epoch` as a clock time ("09:30"), or with its day ("Mon 30 Nov 11:00") when it isn't
  /// `now`'s day in `timeZone`.
  static func timeText(epoch: Int, now: Date, timeZone: TimeZone) -> String {
    let date = Date(timeIntervalSince1970: TimeInterval(epoch))
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = calendar.isDate(date, inSameDayAs: now) ? "HH:mm" : "EEE d MMM HH:mm"
    return formatter.string(from: date)
  }
}
