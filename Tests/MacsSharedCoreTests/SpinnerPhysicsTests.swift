import Foundation
import Testing

@testable import MacsSharedCore

// The shared spinner physics' own suite — moved here from MicroProtocol with the type
// (the phone's DecayArc draws from the same physics as the Mac's ThinkingSpinner).
@Suite struct SpinnerPhysicsTests {
  private let t0 = 1000.0

  // MARK: Gap travel

  @Test func fullSpeedIsOneRevolutionPerSecond() {
    #expect(SpinnerPhysics.gapTravel(0) == 0)
    #expect(SpinnerPhysics.gapTravel(1).isApproximatelyEqual(to: 1 - 1 / 10))  // trapezoid
  }

  @Test func decayIsLinearToZeroAtFiveSeconds() {
    // The trapezoid rule over the linear decay: area to t is t − t²/10.
    for t in [0.5, 1.0, 2.0, 3.0, 4.0] {
      #expect(SpinnerPhysics.gapTravel(t).isApproximatelyEqual(to: t - t * t / 10))
    }
  }

  @Test func travelStopsAtTheDecayTotal() {
    #expect(SpinnerPhysics.gapTravel(5).isApproximatelyEqual(to: 2.5))
    #expect(SpinnerPhysics.gapTravel(10).isApproximatelyEqual(to: 2.5))
    #expect(SpinnerPhysics.gapTravel(60).isApproximatelyEqual(to: 2.5))
  }

  @Test func negativeGapsTravelNothing() {
    #expect(SpinnerPhysics.gapTravel(-1) == 0)
  }

  // MARK: Position

  @Test func positionWithoutDotsIsTheBank() {
    #expect(SpinnerPhysics.position(now: t0, dots: [], banked: 3.25) == 3.25)
    #expect(SpinnerPhysics.position(now: t0, dots: [], banked: 0) == 0)
  }

  @Test func oneSecondAfterADotIsNineTenthsAround() {
    #expect(
      SpinnerPhysics.position(now: t0 + 1, dots: [t0]).isApproximatelyEqual(to: 0.9))
  }

  @Test func dotEverySecondPinsTheSpeedAtFull() {
    // A dot each second: the arc never gets below full speed — each gap is the same
    // 0.9 revolution, so after n gaps it has travelled n × 0.9.
    let dots = (0..<6).map { t0 + Double($0) }
    #expect(
      SpinnerPhysics.position(now: t0 + 6, dots: dots).isApproximatelyEqual(to: 6 * 0.9))
  }

  @Test func dotEveryTwoSecondsSawtooths() {
    // 100 for a second, 80 for a second, reset: each two-second cycle covers the same
    // 0.9 + 0.9−0.2 = … measured directly: two gaps of 1 s and 1 s.
    let dots = [t0, t0 + 2, t0 + 4]
    // Gap of 2 s: 2 − 4/10 = 1.6 revolutions per gap.
    #expect(
      SpinnerPhysics.position(now: t0 + 6, dots: dots).isApproximatelyEqual(to: 3 * 1.6))
  }

  @Test func fiveSecondGapTravelsTheFullDecayThenRests() {
    let dots = [t0]
    #expect(
      SpinnerPhysics.position(now: t0 + 5, dots: dots).isApproximatelyEqual(to: 2.5))
    #expect(
      SpinnerPhysics.position(now: t0 + 8, dots: dots).isApproximatelyEqual(to: 2.5))
  }

  @Test func bankedTravelCarriesForward() {
    #expect(
      SpinnerPhysics.position(now: t0 + 1, dots: [t0], banked: 2)
        .isApproximatelyEqual(to: 2.9))
  }

  @Test func consecutiveGapSumMatchesAnalyticTotal() {
    // Dots at 0, 0.5, 2.0: position at 3.0 is gap(0.5) + gap(1.5) + gap(1.0).
    let dots = [t0, t0 + 0.5, t0 + 2.0]
    let expected =
      SpinnerPhysics.gapTravel(0.5) + SpinnerPhysics.gapTravel(1.5)
      + SpinnerPhysics.gapTravel(1.0)
    #expect(
      SpinnerPhysics.position(now: t0 + 3, dots: dots).isApproximatelyEqual(to: expected))
  }

  // MARK: Folding

  @Test func foldingKeepsTwoDotsAndTheTravel() {
    // Three gaps folded into the bank; the remaining pair's gap stays live.
    let dots = [t0, t0 + 1.0, t0 + 2.0, t0 + 3.0]
    let folded = SpinnerPhysics.folded(dots: dots, banked: 0)
    #expect(folded.dots == [t0 + 2.0, t0 + 3.0])
    #expect(folded.banked.isApproximatelyEqual(to: 2 * SpinnerPhysics.gapTravel(1.0)))
  }

  @Test func foldingIsIdempotentAtTwoDots() {
    let folded = SpinnerPhysics.folded(dots: [t0, t0 + 1], banked: 0.5)
    #expect(folded.dots == [t0, t0 + 1])
    #expect(folded.banked == 0.5)
  }

  @Test func foldingNeverMovesThePosition() {
    let now = t0 + 3.5
    let dots = [t0, t0 + 1.0, t0 + 2.0, t0 + 3.0]
    let before = SpinnerPhysics.position(now: now, dots: dots, banked: 0)
    let folded = SpinnerPhysics.folded(dots: dots, banked: 0)
    let after = SpinnerPhysics.position(now: now, dots: folded.dots, banked: folded.banked)
    #expect(after.isApproximatelyEqual(to: before))
  }

  // MARK: Motion

  @Test func movingOnlyInsideTheDecaySpan() {
    #expect(SpinnerPhysics.isMoving(now: t0 + 1, dots: [t0]))
    #expect(!SpinnerPhysics.isMoving(now: t0 + 5, dots: [t0]))
    #expect(!SpinnerPhysics.isMoving(now: t0, dots: []))
  }
}

extension Double {
  /// Compares within 1e-9 — the physics is analytic; only floating-point rounding
  /// separates exact from approximate.
  func isApproximatelyEqual(to other: Double) -> Bool {
    abs(self - other) < 1e-9
  }
}
