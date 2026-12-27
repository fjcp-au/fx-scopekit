import Foundation

// Stay Awake (fx-agents-arch `docs/2026-11-27-asleep-design.md`): the human sets it in the
// agent with `/stay-awake-on` and `/stay-awake-off`, as `/star` and `/unstar`; the harness keeps
// it in the conversation's `meta.json` and the summary carries it (`stay_awake`, sent only
// when true; `can_stay_awake` says the agent's MICA names the `stay-awake` feature). The
// wire words for asleep stay `away`, `paused`, `pause` and `unpause`.

extension HarnessSessionSummary {
  /// Whether the agent stays awake: for a file session, its agent's summary says (the file
  /// session's own never has the flag); for any other kind, its own.
  public var agentStaysAwake: Bool { agentSummary?.stayAwake ?? stayAwake }

  /// Whether the Stay Awake toggle works: for a file session, its agent's summary says; for
  /// any other kind, its own.
  public var agentCanStayAwake: Bool { agentSummary?.canStayAwake ?? canStayAwake }

  /// Whether the agent is a standing agent (`standing`, maha item 085817): a window close
  /// doesn't stop it. Read as `agentStaysAwake` is: a file session's agent summary says.
  public var agentIsStanding: Bool { agentSummary?.standing ?? standing }
}

/// The line a client sends to set Stay Awake (a line the agent's MICA runs as a command).
public enum HarnessStayAwake {
  /// The line that turns Stay Awake on.
  public static let stayAwakeLine = "/stay-awake-on"
  /// The line that turns it off.
  public static let allowSleepLine = "/stay-awake-off"

  /// The line that sets the flag to `on`.
  public static func line(setting on: Bool) -> String { on ? stayAwakeLine : allowSleepLine }
}
