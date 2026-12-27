import Foundation

/// What to ask before restarting a live session: the Mac's Restart confirmation, shared
/// so the phone's reads exactly the same (v1.25.3; in MacsShared since 4 Nov).
public struct RestartQuestion: Equatable, Sendable {
  /// What the session is doing, as far as the question cares.
  public enum Situation: Equatable, Sendable {
    /// Live and not asking anything: working, idle, paused, starting.
    case running
    /// An open question for the user.
    case waiting
    /// A tool call waiting for approval.
    case approval
    /// Exited or never started: restarts without asking.
    case ended
  }

  public var title: String
  public var message: String
  public var confirmButton: String { "Restart" }

  public init(title: String, message: String) {
    self.title = title
    self.message = message
  }

  /// The question for a session titled `title` in `situation`; nil when it has ended,
  /// since an ended session restarts without asking.
  public static func session(_ title: String, situation: Situation) -> Self? {
    let quoted = "\u{201C}\(title)\u{201D}"
    let ends = "Restarting ends it now and a fresh agent resumes the same conversation here "
    switch situation {
    case .ended:
      return nil
    case .approval, .waiting:
      let waitingFor = situation == .approval ? "waiting for approval" : "waiting for you"
      return Self(
        title: "\(quoted) is \(waitingFor).",
        message: ends + "— anything Micah hasn't finished is lost, and its question will be asked again.")
    case .running:
      return Self(
        title: "\(quoted) is still active.",
        message: ends + "— anything Micah hasn't finished is lost.")
    }
  }

}
