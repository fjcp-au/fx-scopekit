import Foundation

/// A stop asked of an agent, from the summary's `stop` field (fx-microprotocol 7.1.0,
/// `docs/agent-stop.md`): the agent ends its turn and then waits until it is carried on.
/// Absent from a summary when there is no stop.
public struct AgentStop: Equatable, Hashable, Sendable {
  public enum State: Equatable, Hashable, Sendable {
    /// Asked, and the turn is still running.
    case pending
    /// The turn has ended: nothing starts a turn until the user carries it on.
    case stopped
    /// A state this build doesn't know.
    case other(String)

    public init(wire: String) {
      switch wire {
      case "pending": self = .pending
      case "stopped": self = .stopped
      default: self = .other(wire)
      }
    }

    public var wire: String {
      switch self {
      case .pending: "pending"
      case .stopped: "stopped"
      case .other(let name): name
      }
    }
  }

  public var state: State
  /// Who asked: `"felix"`, or the starter's form `<address>/<stamp>`; empty when the wire left
  /// it out. Shown to the user, so display it through `UntrustedText`.
  public var by: String
  /// When it was asked; nil when the wire left it out or it isn't a date-time.
  public var at: Date?

  public init(state: State, by: String = "", at: Date? = nil) {
    self.state = state
    self.by = by
    self.at = at
  }
}
