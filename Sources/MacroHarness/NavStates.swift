import Foundation
import MacsSharedCore
import MamaProtocol

/// The Macromail, Audit trail and Resuming rows' states (navigation states design). Each is a
/// pure function of its model: the first matching row of the design's table wins.
extension NavState {
  /// How long the halo and the Delivering state last after a delivery, in seconds.
  public static let deliveryHaloSpan: TimeInterval = 3

  /// How long a reminder row stays Due either side of its time, in seconds.
  public static let reminderDueSpan: TimeInterval = 15

  /// A reminder row (sidebar design, scki-1). Due (Working, green filled): `queued`, or within
  /// `span` of `next_due`, or within `span` after `last_ran`. Waiting (Resting, blue filled)
  /// otherwise. The words are `due 20:00` whenever Due holds (the time is `last_ran`'s when Due
  /// came from it, else `next_due`'s), else the countdown (`in 12m`) from `rowTime`.
  public static func reminder(
    _ prompt: ScheduledPrompt, now: Date = Date(), timeZone: TimeZone = .current,
    span: TimeInterval = reminderDueSpan
  ) -> NavState {
    func near(_ text: String?) -> Bool {
      guard let text, let date = PromptTime.date(text) else { return false }
      return abs(date.timeIntervalSince(now)) <= span
    }
    var due = prompt.queued || near(prompt.nextDue)
    var words = prompt.rowTime(now: now, timeZone: timeZone)
    if due {
      let time = prompt.clockText(now: now, timeZone: timeZone)
      words = time.isEmpty ? "" : "due " + time
    } else if let text = prompt.lastRan, let date = PromptTime.date(text),
      now >= date, now.timeIntervalSince(date) <= span
    {
      due = true
      words = "due " + ScheduledPrompt.clock(date, now: now, timeZone: timeZone)
    }
    let shown = words.isEmpty ? nil : words
    return due
      ? NavState("Due", .working, words: shown) : NavState("Waiting", .resting, words: shown)
  }

  /// The Macromail row, from `MacromailMonitor`'s phase, held count and last delivery.
  public static func macromail(
    phase: MacromailMonitor.Phase, heldCount: Int, lastDelivery: Date?, now: Date = Date(),
    haloSpan: TimeInterval = deliveryHaloSpan
  ) -> NavState {
    let outlineRed = NavLook(tone: .needsYou, filled: false)
    switch phase {
    case .holding:
      return NavState("Holding", .waitingOnYou, words: heldCount > 0 ? "Holding \(heldCount)" : "Holding")
    case .watching where heldCount > 0:
      return NavState("Holding", .waitingOnYou, words: "Holding \(heldCount)")
    case .exited(let code) where code != 0:
      return NavState("Failed", .off, look: outlineRed, waitingOnYou: true)
    case .failedToStart:
      return NavState("Failed", .off, look: outlineRed, waitingOnYou: true)
    case .incompatible:
      return NavState(
        "Too new", .off, words: "Needs a newer app", look: outlineRed, waitingOnYou: true)
    case .watching:
      if let lastDelivery, now.timeIntervalSince(lastDelivery) < haloSpan {
        return NavState(
          "Delivering", .working, look: NavLook(tone: .working, filled: true, halo: true))
      }
      return NavState("Watching", .resting)
    case .starting:
      return NavState("Starting", .waking)
    case .ended, .exited:
      return NavState("Ended", .off)
    case .off:
      return NavState("Off", .off)
    }
  }

  /// The Audit trail row.
  /// - Parameters:
  ///   - kept: whether there is a log (an unsaved macrospace has none).
  ///   - alarms: the anchor's alarms; any means the log was altered.
  ///   - unseen: the entries not yet seen.
  public static func auditTrail(kept: Bool, alarms: [AuditAlarm], unseen: Int = 0) -> NavState {
    guard kept else { return NavState("Not kept", .off) }
    if let alarm = alarms.first {
      return NavState("Altered", .waitingOnYou, words: "Altered at \(alarm.seq)")
    }
    return NavState("Intact", .resting, words: unseen > 0 ? "Intact, \(unseen) unseen" : "Intact")
  }

  /// The Resuming row, from the resume queue's snapshot.
  public static func resuming(
    _ snapshot: ResumeSnapshot, timeZone: TimeZone = .current
  ) -> NavState {
    let entries = snapshot.entries
    if snapshot.state == .unknown { return NavState("Unknown", .unknown) }
    if entries.isEmpty {
      // a done queue still says what it did (item 013529)
      if !snapshot.resumed.isEmpty { return NavState("Resumed \(snapshot.resumed.count)", .resting) }
      return NavState("Nothing to resume", .off)
    }
    func till(_ epoch: Int?) -> String {
      epoch.map { "Held till " + clock(epoch: $0, timeZone: timeZone) } ?? "Held till reset"
    }
    if snapshot.state == .held {
      switch snapshot.reason {
      case .ask?: return NavState("Waiting for your go", .waitingOnYou)
      case .credit?: return NavState("Out of credit", .waitingOnYou)
      case .rejected?:
        return NavState("Held till reset", .waitingOnYou, words: till(snapshot.resetsAt))
      default: break
      }
    }
    let failed = entries.filter { $0.state == .failed }.count
    if failed > 0 || snapshot.reason == .crashLoop {
      return NavState("Failed", .waitingOnYou, words: "\(max(failed, 1)) failed")
    }
    let queued = entries.filter { $0.state == .queued }.count
    if snapshot.state == .running, entries.contains(where: { $0.state == .starting }) {
      let started = entries.filter { $0.state != .queued && $0.state != .skipped }.count
      return NavState(
        "Resuming", .working, words: "Resuming \(started) of \(entries.count)")
    }
    switch snapshot.state {
    case .paused: return NavState("Paused", .resting)
    case .held:
      let reason = snapshot.reason.map { $0.rawValue.replacingOccurrences(of: "-", with: " ") }
      return NavState("Held", .resting, words: reason.map { "Held for \($0)" } ?? "Held")
    default:
      return NavState("Queued", .resting, words: queued > 0 ? "\(queued) queued" : "Queued")
    }
  }
}
