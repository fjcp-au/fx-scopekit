import Foundation
import QuartzCore
import Testing

@testable import MacsShared

@MainActor
struct WorkingCogLayerTests {
  private func workingLayer(visible: Bool = true) -> WorkingCogLayer {
    let layer = WorkingCogLayer()
    layer.bounds = CGRect(x: 0, y: 0, width: 14, height: 14)
    layer.look = .working
    layer.visible = visible
    return layer
  }

  @Test func aWorkingCogWithNoKickPulsesAndDoesNotSpin() {
    let layer = workingLayer()
    #expect(layer.isPulsing)
    #expect(!layer.isSpinning)
  }

  @Test func aKickSpinsItAndStopsThePulse() {
    let layer = workingLayer()
    layer.kick()
    #expect(layer.isSpinning)
    #expect(!layer.isPulsing)
  }

  @Test func aCogOffScreenNeitherSpinsNorPulses() {
    let layer = workingLayer(visible: false)
    layer.kick()
    #expect(!layer.isSpinning)
    #expect(!layer.isPulsing)
  }

  @Test func anIdleCogNeitherSpinsNorPulses() {
    let layer = WorkingCogLayer()
    layer.look = .idle
    layer.visible = true
    layer.kick()
    #expect(!layer.isSpinning)
    #expect(!layer.isPulsing)
  }

  @Test func aKickLongPastLetsThePulseResume() {
    let layer = workingLayer()
    layer.kick(at: WorkingCogLayer.clock() - 60)
    #expect(!layer.isSpinning)
    #expect(layer.isPulsing)
  }

  @Test func aResetForgetsTheLastSubjectsSpin() {
    let layer = workingLayer()
    layer.kick()
    layer.reset(look: .working, lastKick: WorkingCogLayer.clock() - 60)
    #expect(!layer.isSpinning)
    #expect(layer.isPulsing)
  }

  @Test func theSpinIsEasedToTheDecay() throws {
    let layer = workingLayer()
    layer.kick()
    let spin = try #require(layer.animation(forKey: WorkingCogLayer.spinKey) as? CABasicAnimation)
    #expect(spin.duration > 4.5 && spin.duration <= 5)
  }

  private func toolLayer(visible: Bool = true) -> WorkingCogLayer {
    let layer = WorkingCogLayer()
    layer.bounds = CGRect(x: 0, y: 0, width: 14, height: 14)
    layer.look = .tool
    layer.visible = visible
    return layer
  }

  @Test func aToolCogTicksAndDoesNotPulseOrSpin() {
    let layer = toolLayer()
    #expect(layer.isTicking)
    #expect(!layer.isPulsing)
    #expect(!layer.isSpinning)
  }

  @Test func aKickSpinsAToolCogAndRemovesTheTick() {
    let layer = toolLayer()
    layer.kick()
    #expect(layer.isSpinning)
    #expect(!layer.isTicking)
  }

  @Test func aKickLongPastLetsTheTickResume() {
    let layer = toolLayer()
    layer.kick(at: WorkingCogLayer.clock() - 60)
    #expect(!layer.isSpinning)
    #expect(layer.isTicking)
  }

  @Test func aToolCogOffScreenDoesNotTick() {
    #expect(!toolLayer(visible: false).isTicking)
  }

  @Test func onlyAToolCogTicks() {
    let layer = workingLayer()
    #expect(!layer.isTicking)
    layer.look = .tool
    #expect(layer.isTicking)
    #expect(!layer.isPulsing)
    layer.look = .working
    #expect(!layer.isTicking)
    #expect(layer.isPulsing)
    layer.look = .idle
    #expect(!layer.isTicking)
  }

  @Test func theTickStepsOneToothAndHolds() throws {
    let layer = toolLayer()
    let tick = try #require(layer.animation(forKey: WorkingCogLayer.tickKey) as? CAKeyframeAnimation)
    #expect(tick.duration == 1)
    #expect(tick.isAdditive && tick.isCumulative)
    #expect(tick.repeatCount == .infinity)
    #expect(tick.keyTimes == [0, 0.15, 1])
    let values = try #require(tick.values as? [CGFloat])
    #expect(values[0] == 0)
    #expect(values[1] == values[2])
    #expect(abs(abs(values[1]) - 2 * .pi / CGFloat(WorkingCogLayer.teeth)) < 1e-9)
  }
}
