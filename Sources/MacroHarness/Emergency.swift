import Foundation
import MacsSharedCore

// The emergency provider's wire (fx-microprotocol's `docs/emergency-provider.md`): the scope a
// client's `emergency-on` or `emergency-off` names, the answer a MICA gets (`emergency-result`),
// and the push names. The flags are on the summary and the listing (`emergency`,
// `emergencyProvider`); the accounts' figures are MicroProtocol's `ClaudeAccounts`.

/// Which agents an `emergency-on` or `emergency-off` is about: names, or every agent.
public enum EmergencyScope: Equatable, Hashable, Sendable {
  /// Agents named by `CODE/NAME` address. A client has no microspace of its own, so a bare
  /// name is refused by the harness.
  case agents([String])
  /// Every agent of the macrospace, folder and file agents, active or not.
  case all

  /// The name `all` is reserved: no agent has it, and in `agents` it would be a mistake.
  public static let reservedName = "all"

  /// A valid scope: `all`, or a non-empty list with no empty name and none that reads as `all`
  /// (the harness's `Scope::is_valid`, an exact comparison). The harness refuses an invalid one and says what is
  /// wrong, so a client can check first.
  public var isValid: Bool {
    switch self {
    case .all: return true
    case .agents(let names):
      return !names.isEmpty
        && names.allSatisfy { !$0.isEmpty && $0 != Self.reservedName }
    }
  }

  /// Valid, and sendable from a client: a client has no microspace of its own, so every name
  /// is a `CODE/NAME` address, and the harness refuses a bare one without an answer.
  public var isValidFromClient: Bool {
    guard isValid else { return false }
    switch self {
    case .all: return true
    case .agents(let names):
      return names.allSatisfy { name in
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { !$0.isEmpty }
      }
    }
  }

  /// The scope's fields, flattened beside `type` (and `req`): `agents`, or `all: true`.
  var object: [String: Any] {
    switch self {
    case .all: return ["all": true]
    case .agents(let names): return ["agents": names]
    }
  }

  /// The scope in a decoded request or event; nil without `agents` or `all` true. `all` wins
  /// when both are there, as a valid scope has one of the two.
  init?(object: [String: Any]) {
    let f = HarnessMessage.Fields(object)
    if f.bool("all") == true {
      self = .all
    } else if let names = f.strings("agents") {
      self = .agents(names)
    } else {
      return nil
    }
  }
}

/// How one agent fared in an `emergency-on` or `emergency-off` from a MICA. An open enum: a
/// name this build doesn't know reads as `other`.
public enum EmergencyOutcome: String, Equatable, Hashable, Sendable {
  /// The agent was switched (to the emergency provider, or back).
  case switched
  /// Already there: on the emergency provider, or for `off`, not switched.
  case already
  /// Left as it was; `detail` says why.
  case notSwitched = "not-switched"
  /// Refused; `detail` says why.
  case refused
  /// A name this build doesn't know.
  case other

  public init(wire: String?) { self = wire.flatMap(Self.init(rawValue:)) ?? .other }
}

/// One agent's answer in an `emergency-result`.
public struct EmergencyAgentResult: Equatable, Hashable, Sendable {
  /// The agent's `CODE/NAME` address.
  public var agent: String
  public var outcome: EmergencyOutcome
  /// Why it was refused or not switched; nil when empty.
  public var detail: String?
  /// For a switch, the model before and after, as `provider-changed` labels them.
  public var model: (from: String, to: String)?
  /// For the switch of a limited agent, when Claude resets.
  public var resetsAt: Date?

  public init(
    agent: String, outcome: EmergencyOutcome, detail: String? = nil,
    model: (from: String, to: String)? = nil, resetsAt: Date? = nil
  ) {
    self.agent = agent
    self.outcome = outcome
    self.detail = detail
    self.model = model
    self.resetsAt = resetsAt
  }

  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.agent == rhs.agent && lhs.outcome == rhs.outcome && lhs.detail == rhs.detail
      && lhs.model?.from == rhs.model?.from && lhs.model?.to == rhs.model?.to
      && lhs.resetsAt == rhs.resetsAt
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(agent)
    hasher.combine(outcome)
    hasher.combine(detail)
    hasher.combine(model?.from)
    hasher.combine(model?.to)
    hasher.combine(resetsAt)
  }

  init?(object: [String: Any]) {
    let f = HarnessMessage.Fields(object)
    guard let agent = UntrustedText.display(f.string("agent"), max: 100) else { return nil }
    let model = f.object["model"] as? [String: Any]
    self.init(
      agent: agent, outcome: EmergencyOutcome(wire: f.string("outcome")),
      detail: UntrustedText.display(f.string("detail"), max: 200),
      model: (model?["from"] as? String).flatMap { from in
        (model?["to"] as? String).map { (from: from, to: $0) }
      },
      resetsAt: f.double("resets_at").map { Date(timeIntervalSince1970: $0) })
  }
}

/// A MICA's `emergency-result`: the answer to its `emergency-on` or `emergency-off`. A client
/// never gets it (a client's request is not answered; the new state follows as
/// `provider-changed` and the summary), so it is here for a tool that reads the harness's wire.
public struct EmergencyResult: Equatable, Hashable, Sendable {
  /// The MICA's `req`, repeated.
  public var req: String
  /// One per agent the scope named, in order; empty when the whole request was refused.
  public var results: [EmergencyAgentResult]
  /// A line for the whole request, when it was refused as a whole (an invalid scope, no
  /// emergency provider set); nil when empty.
  public var detail: String?

  public init(req: String, results: [EmergencyAgentResult] = [], detail: String? = nil) {
    self.req = req
    self.results = results
    self.detail = detail
  }

  /// The result in a decoded object; nil without a string `req`. An element of `results`
  /// without an `agent` is skipped.
  public init?(object: [String: Any]) {
    let f = HarnessMessage.Fields(object)
    guard let req = f.string("req") else { return nil }
    self.init(
      req: req,
      results: (f.objects("results") ?? []).compactMap(EmergencyAgentResult.init(object:)),
      detail: UntrustedText.display(f.string("detail"), max: 200))
  }
}

/// The names of the emergency provider's pushes (maha sends them, through isos): the category
/// and the collapse id the wire agrees on.
public enum EmergencyPush {
  /// An agent is held by a limit and the emergency provider could carry it.
  public static let limitedEmergency = "limited-emergency"
  /// Claude has quota again while agents are switched.
  public static let emergencyOver = "emergency-over"
  /// The collapse id of the push that says a non-active limited account's window has reset, so
  /// a repeat of the same one replaces it.
  public static let accountResetCollapseID = "account-reset"
}

extension HarnessSessionSummary {
  /// Whether the agent runs on the emergency provider: for a file session, its agent's summary
  /// says (the file session's own has none); for any other kind, its own.
  public var agentEmergency: Bool { agentSummary?.emergency ?? emergency }

  /// The emergency provider the agent's microspace names; nil when none is set.
  public var agentEmergencyProvider: String? {
    agentSummary?.emergencyProvider ?? emergencyProvider
  }

  /// A front end offers the switch from `emergency_provider` alone: the agent names one and is
  /// not on it now. (Switching back is offered while `agentEmergency`.)
  public var canSwitchToEmergency: Bool { agentEmergencyProvider != nil && !agentEmergency }

  /// The note on where the harness put the agent: the agent's summary's for a file session.
  public var agentPlaced: String? { agentSummary?.placed ?? placed }
}
