import Testing

@testable import MacsSharedCore

/// "The rule for the looks" (item 112312): starting pulses blue, a still disc says a hold,
/// shutting down pulses blue with a stop or ✕ disc, Held is the stop mark's name.
struct LooksRuleTests {
  @Test func heldReplacesStoppedInTheWords() {
    #expect(AgentStatus.stopped.name == "Held")
    #expect(AgentStatus.stoppedHasMail.name == "Held (has mail)")
    #expect(AgentStatus.stopsAfterTurn.name == "Holding after turn")
    #expect(AgentStatus.stopped.token == "stopped", "the token is the wire's, unchanged")
    #expect(WorkerStatus.stopped.name == "Stopped", "a worker that has stopped is unchanged")
    #expect(SessionStatusKind.stopped.words() == "Held")
    #expect(SessionStatusKind.working.words(stopping: true) == "Working · held after this turn")
  }

  @Test func heldWithNoSessionIsAnEmptySparkleWithAPauseDisc() {
    let look = AgentStatus.stopped.look(sessionRuns: false)
    #expect(look.fill == .outline)
    #expect(look.badge == .disc("pause", .idle, scale: 1.3))
    #expect(look.motion == .still)
    #expect(AgentStatus.stopped.look().tone == .idle)
    #expect(AgentStatus.stoppedHasMail.look().tone == .idle)
    #expect(AgentStatus.stoppedHasMail.look().tone == AgentStatus.stopped.look().tone)
  }

  @Test func shuttingDownPulsesBlueWithTheDiscStill() {
    let exiting = AgentStatus.exiting.look()
    #expect(exiting.tone == .idle && exiting.motion == .pulse)
    #expect(exiting.badge == .disc("xmark", .idle, scale: 1.3))
    let stopping = WorkerStatus.stopping.look
    #expect(stopping.tone == .idle && stopping.motion == .pulse)
    #expect(stopping.badge == .disc("stop", .idle, scale: 1.3))
  }

  @Test func thePacerPauseIsASolidTurtleWithNoDisc() {
    let look = AgentStatus.pausedByPacer.look()
    #expect(look.badge == .bare("tortoise.fill", .idle))
    #expect(look.motion == .still)
    for status in AgentStatus.allCases where status != .pausedByPacer {
      #expect(status.look().badge?.symbol != "tortoise.fill", "\(status)")
      #expect(status.look().badge?.symbol != "hourglass", "\(status)")
    }
  }

  @Test func asleepWearsTheMoonOnTheFilledDisc() {
    #expect(AgentStatus.asleep.look().badge == .disc("moon.fill", .idle))
  }

  @Test func noStateSpinsAnyMore() {
    for status in AgentStatus.allCases { #expect(status.look().motion != .spin, "\(status)") }
    for status in WorkerStatus.allCases { #expect(status.look.motion != .spin, "\(status)") }
  }

  @Test func aStartingRowPulses() {
    #expect(NavState.starting.look == NavLook(tone: .idle, filled: true, pulses: true))
    #expect(NavState.starting.level2 == .waking)
    #expect(NavLook.standard(for: .resting).pulses == false)
    #expect(NavLook.standard(for: .waking).pulses)
  }

  @Test func theLocatorIsAnOutlineUntilItHasALocation() {
    let waiting = NavState.locator(hasLocation: false)
    #expect(waiting.name == "Waiting" && waiting.look.filled == false)
    #expect(NavState.locator(hasLocation: true).look.filled)
    #expect(NavState.locator(hasLocation: true).name == "Shared")
  }
}
