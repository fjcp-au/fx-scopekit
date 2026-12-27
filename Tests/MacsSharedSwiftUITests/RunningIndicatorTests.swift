import QuartzCore
import Testing

@testable import MacsShared
@testable import MacsSharedSwiftUI

@Suite("RunningIndicator")
@MainActor
struct RunningIndicatorTests {
  @Test func itStandsStillUntilTold() {
    let layer = RunningIndicatorLayer()
    #expect(!layer.isAnimating, "a new mark rests as a ring")
  }

  @Test func turningHandsOneRepeatingAnimationToTheRenderServer() throws {
    let layer = RunningIndicatorLayer()
    layer.turning = true
    let spin = try #require(layer.animation)
    #expect(spin.keyPath == "transform.rotation.z")
    #expect(spin.repeatCount == .infinity, "it runs on its own, with no timer")
    #expect(!spin.isRemovedOnCompletion)
    #expect(spin.duration == RunningIndicatorLayer.turnDuration)
  }

  @Test func itStepsAroundInsteadOfTurningSmoothly() throws {
    let layer = RunningIndicatorLayer()
    layer.turning = true
    let spin = try #require(layer.animation)
    #expect(spin.calculationMode == .discrete, "held positions, not a tween at sixty frames")
    let angles = try #require(spin.values as? [Double])
    #expect(angles.count == RunningIndicatorLayer.turnSteps)
    #expect(angles.first == 0)
    let step = 2 * Double.pi / Double(RunningIndicatorLayer.turnSteps)
    for (index, angle) in angles.enumerated() {
      #expect(abs(abs(angle) - Double(index) * step) < 1e-9, "each step is a whole share of a turn")
    }
    #expect(abs(angles.last ?? 0) < 2 * Double.pi, "the turn closes on the first position")
    let rate = Double(RunningIndicatorLayer.turnSteps) / RunningIndicatorLayer.turnDuration
    #expect(rate <= 12, "no more than a classic spinner's frames a second")
  }

  @Test func itAsksForTheStepsOwnFrameRates() throws {
    let layer = RunningIndicatorLayer()
    layer.turning = true
    let range = try #require(layer.animation).preferredFrameRateRange
    #expect(range.minimum == 8)
    #expect(range.maximum == 12)
    #expect(range.preferred == 12)
  }

  @Test func aPresentationCopyBuildsNoSublayersOfItsOwn() {
    let layer = RunningIndicatorLayer()
    layer.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
    layer.relayout()
    let copy = RunningIndicatorLayer(layer: layer)
    #expect((copy.sublayers ?? []).isEmpty)
  }

  @Test func itCanTurnAgainAfterStopping() {
    let layer = RunningIndicatorLayer()
    layer.turning = true
    layer.turning = false
    layer.turning = true
    #expect(layer.isAnimating)
  }

  @Test func stoppingRemovesTheAnimation() {
    let layer = RunningIndicatorLayer()
    layer.turning = true
    layer.turning = false
    #expect(!layer.isAnimating, "an ended agent's mark stands still")
  }

  @Test func theLayoutFitsTheBounds() {
    let layer = RunningIndicatorLayer()
    layer.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
    layer.relayout()
    let sublayers = layer.sublayers ?? []
    #expect(sublayers.count == 2, "the ring and the layer that turns")
    let ring = sublayers.first as? CAShapeLayer
    #expect(ring?.path?.boundingBox.width ?? 0 <= 10)
    #expect(ring?.lineWidth == RunningIndicatorLayer.lineWidth)
  }

  #if canImport(AppKit)
    @Test func theViewIsTheSizeAskedAndRestsOffScreen() {
      let view = RunningIndicatorNSView(size: 12)
      #expect(view.intrinsicContentSize.width == 12)
      #expect(view.intrinsicContentSize.height == 12)
      #expect(!view.indicator.isAnimating, "with no window, it does not turn")
      view.live = false
      #expect(!view.indicator.isAnimating)
    }
  #endif
}
