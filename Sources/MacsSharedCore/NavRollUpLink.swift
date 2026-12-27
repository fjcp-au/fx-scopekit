import Foundation

/// The roll-ups' wait for the harness's first list of agents (navigation states design,
/// "Microspace and Macrospace"; roll-up looks design, scki-1): one rule for both apps.
extension NavRollUp {
  /// How long the harness has to list its agents before the rows turn Unknown.
  public static let listWait: TimeInterval = 30

  /// A row's state while the harness hasn't listed its agents: nil once it has; else Starting
  /// until `listWait` after `connectingSince` (a connection not begun yet counts as Starting);
  /// Unknown after that, or when the link failed (red is only for what needs the user).
  public static func unlisted(
    listed: Bool, connectingSince: Date?, failed: Bool, now: Date = Date()
  ) -> NavState? {
    if listed { return nil }
    if failed { return unknown }
    if let since = connectingSince, now.timeIntervalSince(since) >= listWait { return unknown }
    return .starting
  }

  /// A microspace's roll-up: Starting or Unknown while `unlisted` has one, else the highest of
  /// its levels.
  public static func microspace(levels: [(StateLevel2, Bool)], unlisted: NavState?) -> NavState {
    unlisted ?? highest(levels: levels)
  }

  /// The macrospace's roll-up: the highest of its parts. While the harness is Starting it says
  /// Starting, not the roll-up's Resting or Off, unless a part is higher or needs the user.
  public static func macrospace(parts: [NavState], unlisted: NavState?) -> NavState {
    let rolled = highest(parts)
    if unlisted == .starting, rolled.level2 == .resting || rolled.level2 == .off,
      !rolled.waitingOnYou
    {
      return .starting
    }
    return rolled
  }

  private static var unknown: NavState { NavState(StateLevel2.unknown.name, .unknown) }
}

/// The motion of a pulsing look, for the apps' drawn pulses (a symbol's own `.pulse` effect
/// needs no help): one period and the fade's low point, so both apps pulse alike.
public enum NavMotion {
  public struct Pulse: Equatable, Sendable {
    /// A full cycle, there and back.
    public var period: TimeInterval
    /// The opacity at the dim end of the fade; the bright end is 1.
    public var lowOpacity: Double
  }

  public static let pulse = Pulse(period: 1.8, lowOpacity: 0.35)
}
