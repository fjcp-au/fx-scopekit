import Foundation
import MacsSharedCore
import MamaProtocol
import Testing

@testable import MacroHarness

/// The Macromail, Audit trail and Resuming tables (navigation states design).
struct NavStatesTests {
  private let now = Date(timeIntervalSince1970: 1_796_000_000)

  private func mail(_ phase: MacromailMonitor.Phase, held: Int = 0, last: Date? = nil) -> NavState {
    .macromail(phase: phase, heldCount: held, lastDelivery: last, now: now)
  }

  @Test func theMacromailTable() {
    #expect(mail(.holding, held: 3).words == "Holding 3")
    #expect(mail(.watching, held: 2).level2 == .waitingOnYou)
    #expect(mail(.holding).words == "Holding")
    let failed = mail(.exited(2))
    #expect(failed.level2 == .off)
    #expect(failed.waitingOnYou)
    #expect(failed.look == NavLook(tone: .needsYou, filled: false))
    #expect(mail(.exited(nil)).name == "Failed")
    #expect(mail(.failedToStart("x")).name == "Failed")
    let tooNew = mail(.incompatible(protocolVersion: 9))
    #expect(tooNew.words == "Needs a newer app")
    #expect(tooNew.waitingOnYou)
    let delivering = mail(.watching, last: now.addingTimeInterval(-1))
    #expect(delivering.level2 == .working)
    #expect(delivering.look.halo)
    #expect(mail(.watching, last: now.addingTimeInterval(-60)).name == "Watching")
    #expect(mail(.starting).level2 == .waking)
    #expect(mail(.ended).name == "Ended")
    #expect(mail(.exited(0)).name == "Ended")
    #expect(mail(.off).name == "Off")
  }

  @Test func theAuditTrailTable() {
    #expect(NavState.auditTrail(kept: false, alarms: []).name == "Not kept")
    let altered = NavState.auditTrail(kept: true, alarms: [.hashChanged(seq: 1234)])
    #expect(altered.level2 == .waitingOnYou)
    #expect(altered.words == "Altered at 1234")
    #expect(NavState.auditTrail(kept: true, alarms: [], unseen: 3).words == "Intact, 3 unseen")
    #expect(NavState.auditTrail(kept: true, alarms: []).level2 == .resting)
  }

  private func entry(_ state: ResumeEntryState) -> ResumeEntry {
    ResumeEntry(microspace: "a", stamp: "s\(state.rawValue)", state: state)
  }

  /// Item 013529: a done queue that brought agents back is not "Nothing to resume".
  @Test func aDoneQueueSaysWhatItResumed() {
    let agents = [ResumedAgent(microspace: "a", stamp: "s1"), ResumedAgent(microspace: "a", stamp: "s2")]
    let done = NavState.resuming(ResumeSnapshot(resumed: agents))
    #expect(done.name == "Resumed 2")
    #expect(done.level2 == .resting)
    #expect(NavState.resuming(ResumeSnapshot(resumed: [agents[0]])).name == "Resumed 1")
    #expect(NavState.resuming(ResumeSnapshot()).name == "Nothing to resume")
    // a live queue still says what it is doing
    #expect(
      NavState.resuming(ResumeSnapshot(entries: [entry(.queued)], resumed: agents)).name
        != "Resumed 2")
  }

  @Test func theResumingTable() {
    func state(_ snapshot: ResumeSnapshot) -> NavState { .resuming(snapshot) }
    #expect(state(ResumeSnapshot()).name == "Nothing to resume")
    #expect(state(ResumeSnapshot(state: .unknown, entries: [entry(.queued)])).level2 == .unknown)
    #expect(
      state(ResumeSnapshot(state: .held, reason: .ask, entries: [entry(.held)])).name
        == "Waiting for your go")
    #expect(
      state(ResumeSnapshot(state: .held, reason: .credit, entries: [entry(.held)])).name
        == "Out of credit")
    let rejected = state(
      ResumeSnapshot(state: .held, reason: .rejected, resetsAt: 1_796_000_000, entries: [entry(.held)]))
    #expect(rejected.level2 == .waitingOnYou)
    #expect(rejected.words.hasPrefix("Held till "))
    #expect(state(ResumeSnapshot(entries: [entry(.failed), entry(.queued)])).words == "1 failed")
    let resuming = state(ResumeSnapshot(entries: [entry(.starting), entry(.queued)]))
    #expect(resuming.level2 == .working)
    #expect(resuming.words == "Resuming 1 of 2")
    #expect(state(ResumeSnapshot(state: .paused, entries: [entry(.queued)])).name == "Paused")
    #expect(
      state(ResumeSnapshot(state: .held, reason: .load, entries: [entry(.held)])).level2 == .resting)
    let queued = state(ResumeSnapshot(entries: [entry(.queued)]))
    #expect(queued.level2 == .resting)
    #expect(queued.words == "1 queued")
    #expect(state(ResumeSnapshot(entries: [entry(.skipped)])).words == "Queued")
    let load = state(ResumeSnapshot(state: .held, reason: .load, entries: [entry(.held)]))
    #expect(load.words == "Held for load")
    let loop = state(ResumeSnapshot(state: .held, reason: .crashLoop, entries: [entry(.held)]))
    #expect(loop.level2 == .waitingOnYou)
  }

  // The reminder row: Due from 15 s before next_due to 15 s after, within 15 s after last_ran,
  // or while queued; Waiting otherwise.
  private func reminder(offset: TimeInterval, lastRan: TimeInterval? = nil, queued: Bool = false)
    -> NavState
  {
    func stamp(_ seconds: TimeInterval) -> String {
      ISO8601DateFormatter().string(from: now.addingTimeInterval(seconds))
    }
    let prompt = ScheduledPrompt(
      id: "r", label: "x", nextDue: stamp(offset), lastRan: lastRan.map(stamp), queued: queued)
    return NavState.reminder(prompt, now: now, timeZone: TimeZone(identifier: "UTC")!)
  }

  @Test func aReminderIsWaitingUntilItIsDue() {
    let waiting = reminder(offset: 600)
    #expect(waiting.name == "Waiting" && waiting.level2 == .resting)
    #expect(waiting.look == NavLook(tone: .idle, filled: true))
    #expect(!waiting.words.isEmpty && waiting.words == "in 10m")
    #expect(reminder(offset: 16).level2 == .resting)
    #expect(reminder(offset: -16).level2 == .resting)
  }

  @Test func aReminderIsDueAroundItsTimeAfterItRanAndWhileQueued() {
    for offset in [15.0, 0, -15] {
      let due = reminder(offset: offset)
      #expect(due.name == "Due" && due.level2 == .working, "\(offset)")
      #expect(due.look == NavLook(tone: .working, filled: true))
    }
    #expect(reminder(offset: 3600, lastRan: -10).level2 == .working)
    #expect(reminder(offset: 3600, lastRan: -16).level2 == .resting)
    #expect(reminder(offset: 3600, lastRan: 10).level2 == .resting, "a last-ran in the future")
    let queued = reminder(offset: -3600, queued: true)
    #expect(queued.level2 == .working && queued.words.hasPrefix("due "))
    #expect(reminder(offset: 15).words.hasPrefix("due "), "Due before its time: words agree")
    #expect(reminder(offset: 16).words == "in 1m")
    #expect(reminder(offset: -16).words.hasPrefix("due "))
    let ran = reminder(offset: 3600, lastRan: -10)
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "UTC")!
    formatter.dateFormat = "HH:mm"
    let ranAt = formatter.string(from: now.addingTimeInterval(-10))
    #expect(ran.words == "due " + ranAt, "after a run: the time it ran")
  }
}
