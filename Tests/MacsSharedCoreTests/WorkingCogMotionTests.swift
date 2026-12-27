import Testing

@testable import MacsSharedCore

struct WorkingCogMotionTests {
  private func working() -> WorkingCogMotion { WorkingCogMotion(look: .working) }

  @Test func anInactiveCogIsStill() {
    var cog = WorkingCogMotion(look: .inactive)
    cog.kick(at: 10)
    #expect(!cog.isMoving(now: 10.1))
    #expect(!cog.pulses(now: 10.1))
    #expect(cog.turns(now: 11) == 0)
  }

  @Test func halfSpeedTravelsHalfAsFarForTheSameKicks() {
    var full = WorkingCogMotion(look: .working)
    var half = WorkingCogMotion(look: .working, speed: 0.5)
    for time in [10.0, 10.5, 12, 13, 14, 15] {
      full.kick(at: time)
      half.kick(at: time)
    }
    for now in [10.2, 13.5, 16, 30] {
      #expect(abs(half.turns(now: now) * 2 - full.turns(now: now)) < 1e-9, "\(now)")
    }
    // The decay span is the same: both stop five seconds after the last kick.
    #expect(half.stopsAt == full.stopsAt)
    #expect(SpinnerPhysics.gapTravel(5, speed: 0.5) == SpinnerPhysics.gapTravel(5) / 2)
  }

  @Test func anIdleCogIsStillAndIgnoresKicks() {
    var cog = WorkingCogMotion(look: .idle)
    cog.kick(at: 10)
    #expect(!cog.isMoving(now: 10.1))
    #expect(!cog.pulses(now: 10.1))
    #expect(cog.turns(now: 11) == 0)
  }

  @Test func aWorkingCogWithNoKickPulses() {
    let cog = working()
    #expect(cog.pulses(now: 5))
    #expect(!cog.isMoving(now: 5))
    #expect(cog.angle(now: 5) == 0)
  }

  @Test func aKickSpinsItAndStopsThePulse() {
    var cog = working()
    cog.kick(at: 10)
    #expect(cog.isMoving(now: 10.5))
    #expect(!cog.pulses(now: 10.5))
    #expect(cog.turns(now: 10.5) > 0.4, "close to full speed at first")
  }

  @Test func itDecaysToAStopAndThePulseResumes() {
    var cog = working()
    cog.kick(at: 10)
    #expect(cog.isMoving(now: 14.9))
    #expect(!cog.isMoving(now: 15))
    #expect(cog.pulses(now: 15))
    let rest = cog.turns(now: 15)
    #expect(rest == SpinnerPhysics.gapTravel(5))
    #expect(cog.turns(now: 30) == rest, "it stays where it stopped")
    #expect(cog.stopsAt == 15)
  }

  @Test func aKickMidDecayTakesItBackToFullSpeed() {
    var cog = working()
    cog.kick(at: 10)
    cog.kick(at: 13)
    #expect(cog.isMoving(now: 17.9))
    #expect(!cog.isMoving(now: 18))
    let travel = SpinnerPhysics.gapTravel(3) + SpinnerPhysics.gapTravel(5)
    #expect(abs(cog.turns(now: 20) - travel) < 1e-9)
  }

  @Test func theAngleIsTheFractionOfATurn() {
    var cog = working()
    cog.kick(at: 0)
    let turns = cog.turns(now: 5)
    #expect(turns > 1)
    #expect(abs(cog.angle(now: 5) - (turns - turns.rounded(.down))) < 1e-12)
    #expect(cog.angle(now: 5) < 1)
  }

  @Test func aLongRunOfKicksKeepsOnlyTheLastTwoAndMovesTheSame() {
    var many = working()
    var few = working()
    for index in 0..<50 { many.kick(at: Double(index)) }
    for index in 0..<50 { few.kick(at: Double(index)) }
    #expect(many == few)
    let expected = (0..<49).reduce(0.0) { sum, _ in sum + SpinnerPhysics.gapTravel(1) }
    #expect(abs(many.turns(now: 49) - expected) < 1e-9)
  }

  @Test func leavingWorkingStopsItAndForgetsTheKicks() {
    var cog = working()
    cog.kick(at: 10)
    let rest = cog.angle(now: 11)
    cog.set(look: .idle, now: 11)
    #expect(!cog.isMoving(now: 11.1))
    #expect(cog.turns(now: 11.1) == rest)
    #expect(cog.turns(now: 30) == rest)
    cog.set(look: .working, now: 31)
    #expect(cog.pulses(now: 10.2))
  }

  @Test func aKickOlderThanTheLastIsIgnored() {
    var cog = working()
    cog.kick(at: 10)
    cog.kick(at: 9)
    #expect(cog.stopsAt == 15)
  }

  @Test func aToolCogTakesKicksAndSpins() {
    var cog = WorkingCogMotion(look: .tool)
    cog.kick(at: 10)
    #expect(cog.isMoving(now: 10.1))
    #expect(!cog.ticks(now: 10.1))
    #expect(!cog.pulses(now: 10.1))
  }

  @Test func aToolCogTicksWhenStillAndNeverPulses() {
    let cog = WorkingCogMotion(look: .tool)
    #expect(cog.ticks(now: 5))
    #expect(!cog.pulses(now: 5))
    var spun = WorkingCogMotion(look: .tool)
    spun.kick(at: 10)
    #expect(spun.ticks(now: 10 + SpinnerPhysics.decaySpan + 1))
  }

  @Test func onlyAToolCogTicks() {
    #expect(!working().ticks(now: 5))
    #expect(!WorkingCogMotion(look: .idle).ticks(now: 5))
    #expect(!WorkingCogMotion(look: .inactive).ticks(now: 5))
  }

  @Test func movingBetweenWorkingAndToolKeepsTheKicksAndAngle() {
    var cog = working()
    cog.kick(at: 10)
    cog.set(look: .tool, now: 10.5)
    #expect(cog.isMoving(now: 10.6))
    #expect(cog.stopsAt == 15)
    let before = cog.turns(now: 11)
    var plain = working()
    plain.kick(at: 10)
    #expect(before == plain.turns(now: 11))
    cog.set(look: .working, now: 12)
    #expect(cog.stopsAt == 15)
    #expect(cog.turns(now: 13) == plain.turns(now: 13))
  }

  @Test func leavingToolForIdleStopsItAndForgetsTheKicks() {
    var cog = WorkingCogMotion(look: .tool)
    cog.kick(at: 10)
    let rest = cog.angle(now: 11)
    cog.set(look: .idle, now: 11)
    #expect(!cog.isMoving(now: 11.1))
    #expect(cog.turns(now: 30) == rest)
  }

  @Test func theLookIsWorkingUntilTheCallHasRunASecond() {
    #expect(WorkingToolLook.look(toolStartedAt: nil, now: 50) == .working)
    #expect(WorkingToolLook.look(toolStartedAt: 10, now: 10.5) == .working)
    #expect(WorkingToolLook.look(toolStartedAt: 10, now: 11) == .tool)
    #expect(WorkingToolLook.look(toolStartedAt: 10, now: 60) == .tool)
  }

  @Test func theTimeToLookAgainIsOneSecondAfterTheCallBegan() {
    #expect(WorkingToolLook.lookAgainAt(toolStartedAt: nil, now: 10) == nil)
    #expect(WorkingToolLook.lookAgainAt(toolStartedAt: 10, now: 10.4) == 11)
    #expect(WorkingToolLook.lookAgainAt(toolStartedAt: 10, now: 11) == nil)
  }
}
