import Foundation

/// One row of the shared fact table: an agent's facts, and the filters that list it
/// (`showsIdle` false). Each app runs the table through its own path and must list the same
/// rows, so macs and isos cannot differ (082750).
public struct AgentFilterFactRow: Sendable {
  public var name: String
  public var facts: AgentFilter.Conversation
  /// Every filter that lists the row, narrowest first.
  public var listedAt: [AgentFilter]

  public init(name: String, facts: AgentFilter.Conversation, listedAt: [AgentFilter]) {
    self.name = name
    self.facts = facts
    self.listedAt = listedAt
  }
}

extension AgentFilter {
  /// The rows of the shared fact table.
  public static let factTable: [AgentFilterFactRow] = {
    typealias Row = AgentFilter.Conversation
    let wide: [AgentFilter] = [.all, .allFiles]
    let fromActive: [AgentFilter] = [.active] + wide
    let fromAttention: [AgentFilter] = [.attention] + fromActive
    return [
      AgentFilterFactRow(
        name: "running", facts: Row(isRunning: true), listedAt: fromActive),
      AgentFilterFactRow(
        name: "no session, nothing to say", facts: Row(isRunning: false), listedAt: wide),
      AgentFilterFactRow(
        name: "failed, no session", facts: Row(isRunning: false, waitingOnYou: true),
        listedAt: fromAttention),
      AgentFilterFactRow(
        name: "held with mail, no session",
        facts: Row(isRunning: false, hasMail: true), listedAt: fromActive),
      AgentFilterFactRow(
        name: "asleep and red", facts: Row(isRunning: true, isPaused: true, waitingOnYou: true),
        listedAt: fromAttention),
      AgentFilterFactRow(
        name: "asking", facts: Row(isRunning: true, isAsking: true), listedAt: fromActive),
      AgentFilterFactRow(
        name: "idle with a running shell",
        facts: Row(isRunning: true, hasRunningShell: true, isIdle: true), listedAt: fromActive),
      AgentFilterFactRow(
        name: "starred, nothing else", facts: Row(isRunning: false, isStarred: true),
        listedAt: fromAttention),
      AgentFilterFactRow(
        name: "selected", facts: Row(isRunning: false, isSelected: true),
        listedAt: [.selected] + fromAttention),
    ]
  }()
}
