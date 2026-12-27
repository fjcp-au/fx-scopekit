import Foundation
import MacsSharedCore

// Agents starting agents (fx-microprotocol 5.3.0, `docs/agent-starting.md`; the design is
// fx-agents-arch's `docs/agent-starting-design.md`): the vocabulary a front end reads on a
// session summary.

/// What an agent is for, as its starter says (`agents::Role`): `role` on a session
/// summary.
public enum HarnessAgentRole: String, Equatable, Hashable, Sendable, CaseIterable {
  /// Writes and commits a repo's code (one per repo, by instruction).
  case coding
  case design
  case review
  /// Any other job, and a role this build doesn't know.
  case other

  /// The role a wire name gives; `other` for a name a newer build sends.
  public init(wire: String) {
    self = Self(rawValue: wire) ?? .other
  }

  /// The wire name.
  public var wire: String { rawValue }

  /// A role's name for display (`roleName` on a summary or a listing): the wire name as sent,
  /// control characters dropped and cut to 32; nil when absent, empty or `other`.
  public static func displayName(_ wire: String?) -> String? {
    guard let name = UntrustedText.display(wire), name != HarnessAgentRole.other.rawValue
    else { return nil }
    return name
  }
}

extension HarnessSessionSummary {
  /// The `starter` of an agent the human started (the harness's starter constant for a person); any other
  /// starter is the address (`CODE/NAME`) of the agent that started it.
  public static let starterHuman = "felix"

  /// Whether the human started the agent: its `starter` is `"felix"`.
  public var wasStartedByHuman: Bool { starter == Self.starterHuman }

  /// Whether another agent started it: it has a `starter` that isn't `"felix"`.
  public var wasStartedByAgent: Bool {
    guard let starter else { return false }
    return !starter.isEmpty && starter != Self.starterHuman
  }
}
