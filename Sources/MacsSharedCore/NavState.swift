import Foundation

/// How a navigation row's icon looks (arch's `docs/2026-12-01-navigation-states-design.md`):
/// blue for resting or waking, green for working, red only for what needs the user, grey for
/// off, an outline when off, filled when on. No badges. A Starting row and a Winding down row pulse
/// (the rule for the looks, items 112312 and 112313).
public struct NavLook: Equatable, Sendable {
  public var tone: StatusTone
  /// Filled when on, an outline when off.
  public var filled: Bool
  /// The glow after a delivery (Macromail only).
  public var halo: Bool
  /// Fades in and out: a Starting or Winding down row. The apps draw it, as they draw the halo.
  public var pulses: Bool

  public init(tone: StatusTone, filled: Bool, halo: Bool = false, pulses: Bool = false) {
    self.tone = tone
    self.filled = filled
    self.halo = halo
    self.pulses = pulses
  }

  /// The look the design gives each level 2 state.
  public static func standard(for level2: StateLevel2) -> NavLook {
    switch level2 {
    case .off: NavLook(tone: .ended, filled: false)
    case .waking: NavLook(tone: .idle, filled: true, pulses: true)
    case .resting: NavLook(tone: .idle, filled: true)
    case .working: NavLook(tone: .working, filled: true)
    case .waitingOnYou: NavLook(tone: .needsYou, filled: true)
    case .windingDown: NavLook(tone: .idle, filled: true, pulses: true)
    case .unknown: NavLook(tone: .needsYou, filled: false)
    }
  }
}

/// One navigation row's state, from its model: a name, the words for the row, the level 2 state
/// it belongs to and its look. Each row (Macromail, Pacer, Audit trail, Providers, Resuming) has
/// a table that makes one of these; the roll-ups read them.
public struct NavState: Equatable, Sendable {
  /// The state's name, as the design's table has it (`Holding`, `Not kept`).
  public var name: String
  /// The row's words: the name, with a count or a time when it has one (`Holding 3`).
  public var words: String
  public var level2: StateLevel2
  public var look: NavLook
  /// "Waiting on you?" is Yes: every Waiting on you and Unknown state, and the states that need
  /// the user while off (Macromail's Failed and Too new). The roll-ups read it.
  public var waitingOnYou: Bool

  public var level1: StateLevel1 { level2.level1 }

  public init(
    _ name: String, _ level2: StateLevel2, words: String? = nil, look: NavLook? = nil,
    waitingOnYou: Bool? = nil
  ) {
    self.name = name
    self.words = words ?? name
    self.level2 = level2
    self.look = look ?? .standard(for: level2)
    self.waitingOnYou = waitingOnYou ?? (level2 == .waitingOnYou || level2 == .unknown)
  }

  /// A Starting row (Microspace, Macrospace, Macromail): Waking, blue, filled and pulsing.
  public static var starting: NavState { NavState("Starting", .waking) }

  /// The Locator row: Waiting (an empty outline) until it has a location, then Resting.
  public static func locator(hasLocation: Bool) -> NavState {
    hasLocation ? NavState("Shared", .resting) : NavState("Waiting", .off)
  }

  /// The clock time of an epoch second as `18:00` in `timeZone`, for `Held till 18:00`.
  public static func clock(epoch: Int, timeZone: TimeZone = .current) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let parts = calendar.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: Double(epoch)))
    return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
  }
}

/// The roll-ups (Microspace and Macrospace): each takes the highest look under it.
public enum NavRollUp {
  /// The highest state among `states`, as a level 2 state with its standard look. Unknown first
  /// (no status yet is not Off), then Waiting on you, Working, Resting (Waking and Winding down
  /// count as Resting: a roll-up never pulses), and Off: everything under it is off, or nothing is.
  public static func highest(_ states: [NavState]) -> NavState {
    func rank(_ state: NavState) -> Int {
      if state.level2 == .unknown { return 6 }
      if state.waitingOnYou { return 5 }
      switch state.level2 {
      case .working: return 4
      case .resting, .waking, .windingDown: return 3
      default: return 1
      }
    }
    let top = states.map(rank).max() ?? 1
    let level2: StateLevel2 =
      switch top {
      case 6: .unknown
      case 5: .waitingOnYou
      case 4: .working
      case 3: .resting
      default: .off
      }
    return NavState(level2.name, level2)
  }

  /// Level 2 states with their "waiting on you" flag, rolled up. The flag matters: a failed
  /// agent is Off, yet red.
  public static func highest(levels: [(StateLevel2, Bool)]) -> NavState {
    highest(levels.map { NavState($0.0.name, $0.0, waitingOnYou: $0.1) })
  }

  /// A microspace's state from its agents and their workers. `sessionRuns` is one flag for
  /// every agent: when the agents differ (a stopped one with no session is Off, not Resting),
  /// call `highest(levels:)` with each agent's own `level2(sessionRuns:)`.
  public static func highest(
    agents: [AgentStatus], workers: [WorkerStatus], sessionRuns: Bool = true
  ) -> NavState {
    highest(
      levels: agents.map { ($0.level2(sessionRuns: sessionRuns), $0.waitingOnYou) }
        + workers.map { ($0.level2, $0.waitingOnYou) })
  }
}
