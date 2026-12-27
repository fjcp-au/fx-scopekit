import Foundation

// Answering an approval from a notification (fx-macroharness 1.8.0; its protocol's
// "Answering from the notification"): `decide`, and what its answer means.

/// Why a harness refused a `decide`: the rows of its protocol's table.
public enum HarnessDecideRefusal: Equatable, Hashable, Sendable {
  /// `no session s3`: the session has ended (or never ran on this harness).
  case sessionEnded
  /// `the approval N was already answered`: on the Mac, in a watcher, or by an earlier decide.
  case alreadyAnswered
  /// `the approval N is over: the session has asked again since`.
  case askedAgain
  /// `no approval N in this session`: no such ask, or it is a question.
  case noSuchApproval
  /// `this session asks for no approvals`: not an agent's session.
  case noApprovals
  /// `the approval N offers no choice "bogus"`: the id isn't one the gate offered.
  case noSuchChoice
  /// A refusal this build doesn't know, as the harness worded it (possibly empty).
  case other(String)

  /// The harness's `error` message as a refusal.
  public init(message: String) {
    if message.contains(" offers no choice ") {
      self = .noSuchChoice
    } else if message.hasPrefix("no session ") {
      self = .sessionEnded
    } else if message.hasSuffix("was already answered") {
      self = .alreadyAnswered
    } else if message.contains("has asked again since") {
      self = .askedAgain
    } else if message.hasPrefix("no approval ") {
      self = .noSuchApproval
    } else if message == "this session asks for no approvals" {
      self = .noApprovals
    } else {
      self = .other(message)
    }
  }

  /// The refusal in a person's words, for a quiet notification or a line of UI; an
  /// unknown one as the harness put it.
  public var words: String {
    switch self {
    case .sessionEnded: "The agent has stopped."
    case .alreadyAnswered: "It was already answered."
    case .askedAgain: "The agent has asked again since: see its newer notification."
    case .noSuchApproval: "That approval isn't the agent's any more."
    case .noApprovals: "That agent asks for no approvals."
    case .noSuchChoice: "The approval doesn't offer that choice."
    case .other(let message): message.isEmpty ? "The harness refused it." : message
    }
  }
}

/// How a `decide` went.
public enum HarnessDecideOutcome: Equatable, Sendable {
  /// The harness took it: `decision` was sent to the agent.
  case decided(HarnessDecision)
  /// The harness refused it. Final: another connection would be told the same.
  case refused(HarnessDecideRefusal)
  /// The request never reached a harness (the connection failed or has gone), with why.
  /// Another route to the same harness may still work.
  case notReached(String)
  /// The harness answered with something that isn't an answer to a `decide`: likely a
  /// newer protocol than this build reads.
  case unexpected

  /// The outcome a harness's reply makes: `decided`, its `error` as a refusal, anything
  /// else `unexpected`.
  public init(reply: HarnessMessage) {
    switch reply {
    case .decided(_, _, _, let decision): self = .decided(decision)
    case .error(_, _, let message, _): self = .refused(HarnessDecideRefusal(message: message))
    default: self = .unexpected
    }
  }

  /// The outcome of a reply line as the transport returned it (a response body).
  public init(replyLine: String) {
    if let reply = HarnessMessage(line: replyLine) {
      self.init(reply: reply)
    } else {
      self = .unexpected
    }
  }

  /// True when the harness took it.
  public var isDecided: Bool {
    if case .decided = self { true } else { false }
  }

  /// What to tell a person when it wasn't taken; nil when it was. `unexpected` says only
  /// that the answer made no sense: an app adds its own advice (update it).
  public var failureWords: String? {
    switch self {
    case .decided: nil
    case .refused(let refusal): refusal.words
    case .notReached(let why): why
    case .unexpected: "The harness's answer didn't make sense."
    }
  }
}

extension HarnessClient {
  /// Approves or denies the approval `ask` of `session`, attached or not (the `ask` is the
  /// gate's id a push carries as `fx.ask`). A harness's refusal is `refused`; a request
  /// that never reached it is `notReached`, which a caller with another route to the
  /// harness may try on.
  public func decide(
    session: HarnessSessionID, ask: String, decision: HarnessDecision
  ) async -> HarnessDecideOutcome {
    await decide(.decide(session: session, ask: ask, decision: decision))
  }

  /// Answers the approval `ask` of `session` with one of the choices it offered (an
  /// `ApprovalChoice.id`: `HarnessPendingApproval.choices`, a push's `fx.choices`). A taken
  /// answer is `decided(.approve)`: the harness sends the agent the choice, whatever the id
  /// says (cancel included). An id the gate didn't offer is `refused(.noSuchChoice)`. Send it
  /// only for a gate that offered choices: an older harness ignores `choice` and takes
  /// `decision: approve`, so Compact first or Not now would go through as Send.
  public func decide(
    session: HarnessSessionID, ask: String, choice: String
  ) async -> HarnessDecideOutcome {
    await decide(.decideChoice(session: session, ask: ask, choice: choice))
  }

  private func decide(_ request: HarnessRequest) async -> HarnessDecideOutcome {
    await withCheckedContinuation { continuation in
      send(
        request,
        reply: { continuation.resume(returning: HarnessDecideOutcome(reply: $0)) },
        unreached: { continuation.resume(returning: .notReached($0)) })
    }
  }
}
