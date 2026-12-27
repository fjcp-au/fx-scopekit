import Foundation

/// How the working cog looks: one cog shows an agent's (or a shell's) state everywhere.
public enum WorkingCogLook: Sendable, Equatable {
  /// Grey, still.
  case inactive
  /// Blue, still.
  case idle
  /// Blue: pulsing while it is not moving, spinning while kicks keep it moving.
  case working
  /// Blue at full strength, waiting on a tool call (item 140832): it ticks one tooth a second
  /// while it is not moving, and spins on kicks, as `working` does. It never pulses.
  case tool

  /// Whether the look takes kicks: the agent is at work, waiting on the model or on a tool.
  public var isAtWork: Bool { self == .working || self == .tool }
}

/// Which of `working` and `tool` an agent at work shows (item 140832). A call shows only once
/// it has run `threshold` seconds, so a short one changes nothing. The caller gives the time
/// the call began: the transcript's `toolStartedAt`, or a row's first-seen time of `tool`.
public enum WorkingToolLook {
  /// How long a call runs before it shows.
  public static let threshold = 1.0

  /// `.tool` when a call has run at least `threshold` seconds at `now` (`toolStartedAt` and `now`
  /// on the same clock), else `.working`.
  public static func look(toolStartedAt: Double?, now: Double) -> WorkingCogLook {
    guard let toolStartedAt, now - toolStartedAt >= threshold else { return .working }
    return .tool
  }

  /// The time to ask `look` again: when the call reaches `threshold`. Nil when there is no call,
  /// or it has reached it already.
  public static func lookAgainAt(toolStartedAt: Double?, now: Double) -> Double? {
    guard let toolStartedAt, now - toolStartedAt < threshold else { return nil }
    return toolStartedAt + threshold
  }
}

/// The working cog's motion, from `SpinnerPhysics`: each kick sends it to full speed, from
/// which it decays to a stop over five seconds. Pure and clockless: ask it where the cog is
/// at a time, and whether it moves or pulses then.
///
/// - Only the looks at work (`working` and `tool`) move: a kick in any other look is ignored,
///   so an idle or inactive cog never spins.
/// - While kicks keep it moving it spins and does not pulse or tick; when it has stopped and
///   the agent still works, `working` pulses and `tool` ticks (`ticks(now:)`).
/// - Moving between `working` and `tool` keeps the kicks and the angle.
public struct WorkingCogMotion: Sendable, Equatable {
  public private(set) var look: WorkingCogLook
  private var kicks: [Double] = []
  private var banked = 0.0
  /// The top speed in turns a second, which each kick sends it to: one for an agent's
  /// sparkle (`SpinnerPhysics.fullSpeed`), half for a shell's cog.
  public let speed: Double

  public init(look: WorkingCogLook = .inactive, speed: Double = SpinnerPhysics.fullSpeed) {
    self.look = look
    self.speed = speed
  }

  /// Changes the look at `now`. Leaving the looks at work stops the cog where it is at `now`
  /// (it does not snap upright) and forgets its kicks; moving between `working` and `tool`
  /// keeps them.
  public mutating func set(look: WorkingCogLook, now: Double) {
    guard look != self.look else { return }
    if !look.isAtWork {
      let rest = angle(now: now)
      kicks = []
      banked = rest
    }
    self.look = look
  }

  /// A kick at `time` (seconds on any steady clock, the same one `angle` is asked with).
  /// Ignored unless the look is at work, and ignored when it is older than the last kick.
  public mutating func kick(at time: Double) {
    guard look.isAtWork else { return }
    if let last = kicks.last, time < last { return }
    kicks.append(time)
    let folded = SpinnerPhysics.folded(dots: kicks, banked: banked, speed: speed)
    kicks = folded.dots
    banked = folded.banked
  }

  /// The cog's position in turns at `now`; the fraction is its angle.
  public func turns(now: Double) -> Double {
    SpinnerPhysics.position(now: now, dots: kicks, banked: banked, speed: speed)
  }

  /// The angle in turns, 0 up to (not including) 1.
  public func angle(now: Double) -> Double {
    let turns = turns(now: now)
    return turns - turns.rounded(.down)
  }

  /// Whether the cog is turning at `now`: at work, and the newest kick inside the decay.
  public func isMoving(now: Double) -> Bool {
    look.isAtWork && SpinnerPhysics.isMoving(now: now, dots: kicks)
  }

  /// Whether the cog pulses at `now`: working, and not moving.
  public func pulses(now: Double) -> Bool {
    look == .working && !isMoving(now: now)
  }

  /// Whether the cog ticks round a tooth a second at `now`: the `tool` look, and not moving.
  public func ticks(now: Double) -> Bool {
    look == .tool && !isMoving(now: now)
  }

  /// The time the cog stops moving after its newest kick, nil when it has none.
  public var stopsAt: Double? {
    kicks.last.map { $0 + SpinnerPhysics.decaySpan }
  }
}
