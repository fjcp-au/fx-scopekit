import Foundation

// The levels the agent and worker states share (agent and worker states design,
// fx-agents-arch `docs/2026-12-01-agent-states-design.md`). `AgentStatus` and `WorkerStatus`
// are Level 3; each says its own Level 2 and Level 1.

/// Level 1: whether it runs.
public enum StateLevel1: String, Sendable, Equatable, CaseIterable {
  case off = "Off"
  case on = "On"
  case unknown = "Unknown"

  /// The words.
  public var name: String { rawValue }
}

/// Level 2: what it is doing, in a group of states.
public enum StateLevel2: String, Sendable, Equatable, CaseIterable {
  case off = "Off"
  case waking = "Waking"
  case resting = "Resting"
  case working = "Working"
  case waitingOnYou = "Waiting on you"
  case windingDown = "Winding down"
  case unknown = "Unknown"

  /// The words.
  public var name: String { rawValue }

  /// Level 1 of this group: Off for Off, Unknown for Unknown, On for the rest.
  public var level1: StateLevel1 {
    switch self {
    case .off: .off
    case .unknown: .unknown
    default: .on
    }
  }
}

/// Whether mail wakes an agent in this state (the agents' preview's "Mail wakes it?").
public enum MailWake: Sendable, Equatable {
  case yes
  case no
  /// A running agent takes its mail itself, once up or at a turn's end.
  case notApplicable
  /// Exiting: held until MICA exits, then routed afresh.
  case later
  /// A state this build doesn't know.
  case unknown
}

/// What the user can do to a worker in this state (the workers' preview's "You can").
public enum WorkerAction: Sendable, Equatable {
  case view
  case stop
  case cancel
  case close
  case answer
}
