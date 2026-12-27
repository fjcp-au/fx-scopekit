import Foundation

/// The Quit dialog's words when agents are mid-turn (arch's `docs/resume-after-relaunch-design.md`,
/// "Quitting with work in flight"): it names them and offers "Quit now" (they resume on
/// relaunch; the default) or "Quit when their turns end" (bounded: after
/// `waitLimit` it quits anyway). With nothing mid-turn there is no question, and the app
/// quits at once. As `RestartQuestion` is for a restart.
public struct ResumeQuitQuestion: Equatable, Sendable {
  /// The agents mid-turn, by the names a row shows, as given.
  public var agents: [String]
  /// The app, in its message.
  public var appName: String

  /// How long "Quit when their turns end" waits before it quits anyway.
  public static let waitLimit: Duration = .seconds(5 * 60)

  /// How many names the message lists before it says "and N more".
  public static let namesShown = 5

  public static let quitNowTitle = "Quit now"
  public static let quitWhenTurnsEndTitle = "Quit when their turns end"
  public static let cancelTitle = "Cancel"

  /// The question for these agents; nil when none is mid-turn.
  public init?(midTurn agents: [String], appName: String = "the app") {
    guard !agents.isEmpty else { return nil }
    self.agents = agents
    self.appName = appName
  }

  /// Whether an agent in this summary `state` (`HarnessSessionSummary.state`) is mid-turn:
  /// at work (`working`), or stopped on an approval or a question (`approval`, `waiting`).
  /// One at its prompt (`idle`), paused, or starting up is not. The caller asks it of agent
  /// sessions only (not of a terminal, reports or resume session).
  public static func isMidTurn(state: String?) -> Bool {
    state == "working" || state == "approval" || state == "waiting"
  }

  public var title: String {
    agents.count == 1 ? "An agent is mid-turn" : "Agents are mid-turn"
  }

  /// The names, as the message lists them: up to `namesShown`, then "and N more".
  public var namesText: String {
    let shown = agents.prefix(Self.namesShown).joined(separator: ", ")
    let more = agents.count - Self.namesShown
    return more > 0 ? "\(shown) and \(more) more" : shown
  }

  public var message: String {
    let minutes = Int(Self.waitLimit.components.seconds / 60)
    let ending = "\(appName) quits anyway after \(minutes) minutes"
    if agents.count == 1 {
      return
        "\(namesText) is in the middle of a turn. Quit now, and it resumes when \(appName) opens again; or wait for its turn to end (\(ending))."
    }
    return
      "\(namesText) are in the middle of a turn. Quit now, and they resume when \(appName) opens again; or wait for their turns to end (\(ending))."
  }
}
