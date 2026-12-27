import Foundation

// Starred agents (fx-microprotocol 6.5.0, `docs/star-agents.md`): the human stars an agent
// with `/star` in it; the harness keeps it in the conversation's `meta.json` and the summary
// (`HarnessSessionSummary.isStarred`) and the `conversations` list (`HarnessConversation.isStarred`)
// carry it. `meta-changed`, the event MICA sends its harness, never reaches a client.

extension HarnessSessionSummary {
  /// Whether the agent is starred: for a file session, its agent's summary says (the file
  /// session's own never has the star); for any other kind, its own.
  public var agentIsStarred: Bool { agentSummary?.isStarred ?? isStarred }
}

/// The shared rule for ordering starred agents.
public enum HarnessStarred {
  /// `items` with the starred ones first, each group keeping its order: a stable partition,
  /// so apply it to a group's rows after they are in the order they would have had. With none
  /// starred it returns `items` unchanged.
  public static func starredFirst<S: Sequence>(
    _ items: S, isStarred: (S.Element) -> Bool
  ) -> [S.Element] {
    var starred: [S.Element] = []
    var rest: [S.Element] = []
    for item in items {
      if isStarred(item) { starred.append(item) } else { rest.append(item) }
    }
    return starred + rest
  }
}
