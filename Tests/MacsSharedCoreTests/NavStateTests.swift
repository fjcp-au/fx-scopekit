import Foundation
import Testing

@testable import MacsSharedCore

/// The Pacer table and the roll-ups (navigation states design).
struct NavStateTests {
  @Test func theStandardLooksFollowTheColorRule() {
    #expect(NavLook.standard(for: .off) == NavLook(tone: .ended, filled: false))
    #expect(NavLook.standard(for: .resting) == NavLook(tone: .idle, filled: true))
    #expect(NavLook.standard(for: .waking) == NavLook(tone: .idle, filled: true, pulses: true))
    #expect(NavLook.standard(for: .working) == NavLook(tone: .working, filled: true))
    #expect(NavLook.standard(for: .waitingOnYou) == NavLook(tone: .needsYou, filled: true))
    #expect(NavLook.standard(for: .windingDown) == NavLook(tone: .idle, filled: true, pulses: true))
    #expect(NavLook.standard(for: .windingDown).pulses && NavLook.standard(for: .waking).pulses)
    #expect(!NavLook.standard(for: .waitingOnYou).pulses && NavLook.standard(for: .waitingOnYou).filled, "red filled: needs you")
    #expect(!NavLook.standard(for: .unknown).filled, "red outline: unknown")
    #expect(NavLook.standard(for: .unknown) == NavLook(tone: .needsYou, filled: false))
  }

  @Test func waitingOnYouIsYesForWaitingAndUnknown() {
    #expect(NavState("x", .waitingOnYou).waitingOnYou)
    #expect(NavState("x", .unknown).waitingOnYou)
    #expect(!NavState("x", .off).waitingOnYou)
    #expect(NavState("x", .off, waitingOnYou: true).waitingOnYou)
  }

  @Test func thePacerTable() {
    #expect(NavState.pacer(nil).name == "Starting")
    #expect(NavState.pacer(nil).level2 == .waking)
    #expect(NavState.pacer(Pacing(policy: .off)).level2 == .off)
    #expect(NavState.pacer(Pacing(policy: .other("x"))).level2 == .unknown)
    let credit = Pacing(policy: .finish, speed: .stopped, reason: .credit)
    #expect(NavState.pacer(credit).level2 == .waitingOnYou)
    let slowing = NavState.pacer(Pacing(policy: .finish, speed: .slowing))
    #expect(slowing.level2 == .working)
    #expect(slowing.words == "Slowing")
    let stopped = NavState.pacer(Pacing(policy: .finish, speed: .stopped, reason: .window))
    #expect(stopped.level2 == .working)
    #expect(stopped.words == "Stopped")
    #expect(NavState.pacer(Pacing(policy: .finish, speed: .maximum)).level2 == .resting)
    #expect(NavState.pacer(Pacing(policy: .finish, speed: .onCourse)).level2 == .resting)
    let learning = NavState.pacer(Pacing(policy: .finish, speed: .onCourse, reason: .learning))
    #expect(learning.words == "Learning")
    #expect(NavState.pacer(Pacing(policy: .finish, speed: .other("x"))).level2 == .unknown)
    #expect(NavState.pacer(Pacing(policy: .finish)).level2 == .unknown)
  }

  @Test func aRollUpTakesTheHighestLook() {
    func up(_ levels: StateLevel2...) -> StateLevel2 {
      NavRollUp.highest(levels: levels.map { ($0, $0 == .waitingOnYou || $0 == .unknown) }).level2
    }
    #expect(up() == .off)
    #expect(up(.off, .off) == .off)
    #expect(up(.off, .windingDown) == .resting, "Winding down folds into Resting")
    #expect(!NavRollUp.highest(levels: [(.off, false), (.windingDown, false)]).look.pulses)
    #expect(up(.windingDown, .resting) == .resting)
    #expect(up(.waking, .off) == .resting)
    #expect(up(.resting, .working) == .working)
    #expect(up(.working, .waitingOnYou) == .waitingOnYou)
    #expect(up(.waitingOnYou, .unknown) == .unknown)
  }

  @Test func aFailedAgentAndAWorkerWithMailRollUpRed() {
    #expect(NavRollUp.highest(agents: [.failed], workers: []).level2 == .waitingOnYou)
    #expect(NavRollUp.highest(agents: [.stoppedHasMail], workers: []).level2 != .waitingOnYou, "held with mail waits for a carry-on")
    #expect(NavRollUp.highest(agents: [], workers: [.failedHarness]).level2 == .waitingOnYou)
  }

  @Test func thePacerStopNamesItsReset() {
    let zone = TimeZone(identifier: "Australia/Melbourne")!
    let window = PaceWindow(name: "five_hour", resetsAt: Date(timeIntervalSince1970: 1_796_108_400))
    let pacing = Pacing(policy: .finish, speed: .stopped, reason: .window, windows: [window])
    #expect(NavState.pacer(pacing, timeZone: zone).words == "Stopped till 18:00")
  }

  @Test func aStateThatNeedsYouWhileOffRollsUpAsWaitingOnYou() {
    let failed = NavState("Failed", .off, waitingOnYou: true)
    #expect(NavRollUp.highest([failed, NavState("x", .resting)]).level2 == .waitingOnYou)
  }

  @Test func anUnlistedRowIsStartingThenUnknown() {
    let began = Date(timeIntervalSince1970: 1_000)
    func state(_ after: TimeInterval?, listed: Bool = false, failed: Bool = false) -> NavState? {
      NavRollUp.unlisted(
        listed: listed, connectingSince: after == nil ? nil : began,
        failed: failed, now: began.addingTimeInterval(after ?? 0))
    }
    #expect(state(0, listed: true) == nil)
    #expect(state(nil) == .starting)
    #expect(state(29) == .starting)
    #expect(state(29)?.look.pulses == true)
    #expect(state(31)?.level2 == .unknown)
    #expect(state(30)?.level2 == .unknown)
    #expect(state(0, failed: true)?.level2 == .unknown)
  }

  @Test func aMicrospaceIsStartingBeforeItsAgentsAndTheirHighestAfter() {
    let levels: [(StateLevel2, Bool)] = [(.working, false), (.resting, false)]
    #expect(NavRollUp.microspace(levels: levels, unlisted: .starting) == .starting)
    #expect(NavRollUp.microspace(levels: levels, unlisted: nil).level2 == .working)
    let unknown = NavState("Unknown", .unknown)
    #expect(NavRollUp.microspace(levels: levels, unlisted: unknown) == unknown)
  }

  @Test func aStartingMacrospacePulsesUnlessAPartIsHigher() {
    let resting = NavState("Resting", .resting)
    let off = NavState("Off", .off)
    #expect(NavRollUp.macrospace(parts: [resting, off], unlisted: .starting) == .starting)
    #expect(NavRollUp.macrospace(parts: [off], unlisted: .starting).look.pulses)
    #expect(NavRollUp.macrospace(parts: [], unlisted: .starting) == .starting)
    #expect(NavRollUp.macrospace(parts: [resting], unlisted: nil).level2 == .resting)
    #expect(
      NavRollUp.macrospace(parts: [resting, NavState("Working", .working)], unlisted: .starting)
        .level2 == .working)
    #expect(
      NavRollUp.macrospace(parts: [resting, NavState("Waiting", .waitingOnYou)], unlisted: .starting)
        .level2 == .waitingOnYou)
    let unknown = NavState("Unknown", .unknown)
    #expect(NavRollUp.macrospace(parts: [resting], unlisted: unknown).level2 == .resting)
  }

  @Test func theSharedPulseHasAPeriodAndALowPoint() {
    #expect(NavMotion.pulse.period > 0)
    #expect(NavMotion.pulse.lowOpacity > 0 && NavMotion.pulse.lowOpacity < 1)
  }

  @Test func theClockIsTheZonesTime() {
    let zone = TimeZone(identifier: "Australia/Melbourne")!
    // 2026-12-01 07:00 UTC is 18:00 in Melbourne (+11:00).
    #expect(NavState.clock(epoch: 1_796_108_400, timeZone: zone) == "18:00")
  }
}
