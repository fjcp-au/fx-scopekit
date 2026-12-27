import Foundation

/// The working spinner's motion: a sawtooth decay driven by MICA's thinking dots
/// (the user's design, after the pulse stepper read as jitter under irregular dots).
/// Each dot sets the rotation speed to full — the pleasant, standard "work in
/// progress" pace — from which it decays linearly to a standstill over five seconds;
/// a dot arriving mid-decay takes it straight back to full, never past it.
///
/// Position is computed analytically from the dot times: the arc's travel is the sum
/// of the travel between consecutive dots (each gap's integral of the decay curve),
/// plus whatever is banked from dots already folded away. Pure and clockless — the
/// model asks "where is it now?" each frame and holds no motion state of its own.
///
/// Lives in MacsSharedCore (Foundation only, so MicroProtocol can use it on Linux) because
/// both screens draw the arc from it: the Mac's pane (its state on `MicaTranscript`)
/// and the phone's TranscriptScreen.
public enum SpinnerPhysics {
  /// Full speed, in revolutions per second: one revolution a second at speed 100.
  public static let fullSpeed = 1.0
  /// A shell's cog turns at half the sparkle's speed: both apps pass this as the `speed`.
  public static let shellSpeed = 0.5
  /// Seconds from a dot to a standstill: speed 100 decays 20 units a second to 0.
  public static let decaySpan = 5.0

  /// The travel, in revolutions, across a gap of `gap` seconds: full speed decaying
  /// linearly to zero across `decaySpan` — the area under that line, capped at the
  /// all-the-decay total (the arc sits still once the decay is spent).
  /// `speed` is the top speed in revolutions a second (default `fullSpeed`): a shell's cog
  /// takes half of it, and travels half as far for the same kicks.
  public static func gapTravel(_ gap: Double, speed: Double = fullSpeed) -> Double {
    let g = max(0, gap)
    return g >= decaySpan ? decaySpan * speed / 2 : g * (1 - g / (2 * decaySpan)) * speed
  }

  /// The arc's position, in revolutions, at `now`: the banked travel, the travel
  /// between the consecutive dot times in `dots`, and the travel since the newest dot.
  /// An empty `dots` is just the bank (a spinner that has seen no dots yet).
  public static func position(
    now: Double, dots: [Double], banked: Double = 0, speed: Double = fullSpeed
  ) -> Double {
    guard let last = dots.last else { return banked }
    let between = zip(dots, dots.dropFirst()).map { gapTravel($1 - $0, speed: speed) }.reduce(0, +)
    return banked + between + gapTravel(now - last, speed: speed)
  }

  /// Folds every dot but the two most recent into the bank, so a long turn's dot
  /// history stays two entries without moving the position.
  public static func folded(
    dots: [Double], banked: Double, speed: Double = fullSpeed
  ) -> (dots: [Double], banked: Double) {
    var dots = dots
    var banked = banked
    while dots.count > 2 {
      banked += gapTravel(dots[1] - dots[0], speed: speed)
      dots.removeFirst()
    }
    return (dots, banked)
  }

  /// Whether the arc is still turning: only while the newest dot is inside the decay
  /// span. The view pauses its timeline when this is false — no frames spent on an
  /// arc at rest — and a fresh dot un-pauses it by arriving.
  public static func isMoving(now: Double, dots: [Double]) -> Bool {
    guard let last = dots.last else { return false }
    return now - last < decaySpan
  }
}
