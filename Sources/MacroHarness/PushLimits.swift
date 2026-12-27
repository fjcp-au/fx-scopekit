import Foundation
import MacsSharedCore

// The `fx` part of the pushes maha sends about usage limits and the cold-resume gate
// (fx-macroharness; arch's `docs/2026-11-26-limits-and-cold-resume-design.md`), and what
// their notification actions send. Foundation only, so an app reads a push's `userInfo` and
// answers a button without a UIKit or an AppKit in this package.
//
// Two categories, added to the approval, approval-timed and question ones an app already has:
//
// - `cold-resume`: an approval (or several) to resume on a cold cache. Actions: Compact
//   first, Send, Not now; each sends a `decide` with a `choice` for the one gate (`fx.session`
//   and `fx.ask`) or for every entry of `fx.gates`.
// - `yes-no-cancel`: a yes/no/cancel question (mitp's `ask-yes-no`). Actions: Yes, No, Cancel;
//   each sends a `decide` with a `choice` for the one gate, as cold-resume's do.
// - `limited`: agents stopped by a usage limit (only when a top-up lifts it, or it is
//   credit). Passive, updated in place. Action: Try now, which sends a `resume-go` for each of
//   `fx.agents` to the resume session.
//
// All additive: an absent field reads as absent, and a push without an `fx` reads as none.

/// One gate a cold-resume push is about: `HarnessClient.decide(session:ask:choice:)` answers it.
public struct HarnessPushGate: Equatable, Hashable, Sendable {
  public var session: HarnessSessionID
  public var ask: String

  public init(session: HarnessSessionID, ask: String) {
    self.session = session
    self.ask = ask
  }
}

/// One stopped agent a `limited` push is about: a conversation, named as a resume entry is, and
/// the agent's session.
public struct HarnessPushAgent: Equatable, Hashable, Sendable {
  public var session: HarnessSessionID
  /// Relative to the macrospace root, `.` for the root.
  public var microspace: String
  public var stamp: String

  public init(session: HarnessSessionID, microspace: String, stamp: String) {
    self.session = session
    self.microspace = microspace
    self.stamp = stamp
  }

  /// The conversation as a `resume-go` names it.
  public var target: ResumeTarget { ResumeTarget(microspace: microspace, stamp: stamp) }
}

/// A button of a limits push: the action's id (what the notification reports back), its
/// title, and what it sends.
public enum HarnessPushAction: String, Equatable, Hashable, Sendable, CaseIterable {
  /// `cold-resume`: compact the conversation first, then resume (`choice` `compact`).
  case compact = "cold-resume-compact"
  /// `cold-resume`: resume now, on a cold cache (`choice` `send`).
  case send = "cold-resume-send"
  /// `cold-resume`: don't resume (`choice` `cancel`).
  case notNow = "cold-resume-cancel"
  /// `limited`: try the stopped agents now (`resume-go` for each).
  case tryNow = "limited-try-now"
  /// `yes-no-cancel`: answer yes (`choice` `yes`).
  case yes = "yes-no-cancel-yes"
  /// `yes-no-cancel`: answer no (`choice` `no`).
  case no = "yes-no-cancel-no"
  /// `yes-no-cancel`: cancel the question (`choice` `cancel`).
  case cancel = "yes-no-cancel-cancel"

  /// The notification category of a cold-resume push.
  public static let coldResumeCategory = "cold-resume"
  /// The notification category of a yes/no/cancel question's push.
  public static let yesNoCancelCategory = "yes-no-cancel"
  /// The notification category of a limited push.
  public static let limitedCategory = "limited"
  /// The collapse id of the cold-resume push (one notification, updated in place).
  public static let coldResumeCollapseID = "cold-resume"

  /// The actions of a category, in the order a notification lists them; empty for a category
  /// that isn't one of these.
  public static func actions(forCategory category: String) -> [HarnessPushAction] {
    switch category {
    case coldResumeCategory: [.compact, .send, .notNow]
    case yesNoCancelCategory: [.yes, .no, .cancel]
    case limitedCategory: [.tryNow]
    default: []
    }
  }

  /// The category a gate's choice ids (as a set) call for: `cold-resume`, `yes-no-cancel`, or
  /// nil for any other gate (the same test as maha's `push_category`).
  public static func category(forChoices choices: ApprovalChoices?) -> String? {
    guard let choices else { return nil }
    switch Set(choices.items.map(\.id)) {
    case ApprovalChoices.coldResumeIDs: return coldResumeCategory
    case ApprovalChoices.yesNoCancelIDs: return yesNoCancelCategory
    default: return nil
    }
  }

  /// The category the action belongs to.
  public var category: String {
    switch self {
    case .tryNow: Self.limitedCategory
    case .yes, .no, .cancel: Self.yesNoCancelCategory
    case .compact, .send, .notNow: Self.coldResumeCategory
    }
  }

  /// What the button says.
  public var title: String {
    switch self {
    case .compact: ApprovalChoices.coldLabels[ApprovalChoices.compact] ?? "Compact first"
    case .send: ApprovalChoices.coldLabels[ApprovalChoices.send] ?? "Send"
    case .notNow: "Not now"
    case .tryNow: "Try now"
    case .yes: ApprovalChoices.yesNoLabels[ApprovalChoices.yes] ?? "Yes"
    case .no: ApprovalChoices.yesNoLabels[ApprovalChoices.no] ?? "No"
    case .cancel: ApprovalChoices.yesNoLabels[ApprovalChoices.cancel] ?? "Cancel"
    }
  }

  /// The choice a cold-resume button answers with; nil for Try now.
  public var choiceID: String? {
    switch self {
    case .compact: ApprovalChoices.compact
    case .send: ApprovalChoices.send
    case .notNow, .cancel: ApprovalChoices.cancel
    case .yes: ApprovalChoices.yes
    case .no: ApprovalChoices.no
    case .tryNow: nil
    }
  }
}

/// One `decide` with a `choice`: what a cold-resume button sends for one gate.
public struct HarnessChoiceAnswer: Equatable, Hashable, Sendable {
  public var session: HarnessSessionID
  public var ask: String
  public var choice: String

  public init(session: HarnessSessionID, ask: String, choice: String) {
    self.session = session
    self.ask = ask
    self.choice = choice
  }

  /// The request that sends it.
  public var request: HarnessRequest {
    .decideChoice(session: session, ask: ask, choice: choice)
  }
}

/// A push's `fx` object, as far as limits, the cold-resume gate and the yes-no-cancel
/// question go. The rest of it (`harness`, `session`, `kind`, `location`, `conversation`, `ask`) an app reads as it did.
public struct HarnessLimitsPush: Equatable, Sendable {
  /// A cold-resume approval's choices and the one to highlight (absent for another approval).
  public var choices: ApprovalChoices?
  /// The one gate of a single cold-resume push (`fx.session` and `fx.ask`); nil without both.
  public var gate: HarnessPushGate?
  /// Every gate of a combined cold-resume push (`fx.gates`); empty for a single one.
  public var gates: [HarnessPushGate]
  /// The limit a `limited` push is about.
  public var limit: LimitStatus?
  /// Whether trying now is worth offering (the limit may have lifted, or can be topped up).
  public var tryNow: Bool
  /// The agents a `limited` push is about.
  public var agents: [HarnessPushAgent]
  /// The limit has lifted: the notification says so (and drops Try now).
  public var ended: Bool

  public init(
    choices: ApprovalChoices? = nil, gate: HarnessPushGate? = nil, gates: [HarnessPushGate] = [],
    limit: LimitStatus? = nil, tryNow: Bool = false, agents: [HarnessPushAgent] = [],
    ended: Bool = false
  ) {
    self.choices = choices
    self.gate = gate
    self.gates = gates
    self.limit = limit
    self.tryNow = tryNow
    self.agents = agents
    self.ended = ended
  }

  /// From a push's `userInfo`: its `fx` object. Nil without one.
  public init?(userInfo: [AnyHashable: Any]) {
    guard let fx = userInfo["fx"] as? [String: Any] else { return nil }
    self.init(fx: fx)
  }

  /// From a decoded `fx` object. A gate or agent missing a field is dropped.
  public init(fx: [String: Any]) {
    let f = HarnessMessage.Fields(fx)
    let gate: HarnessPushGate? =
      if let session = f.string("session"), let ask = f.string("ask"), !ask.isEmpty {
        HarnessPushGate(session: session, ask: ask)
      } else {
        nil
      }
    self.init(
      choices: ApprovalChoices.decode(choices: fx["choices"], default: f.string("default")),
      gate: gate,
      gates: (f.objects("gates") ?? []).compactMap { item in
        let g = HarnessMessage.Fields(item)
        guard let session = g.string("session"), let ask = g.string("ask"), !ask.isEmpty else {
          return nil
        }
        return HarnessPushGate(session: session, ask: ask)
      },
      limit: (fx["limit"] as? [String: Any]).map { limit in
        let l = HarnessMessage.Fields(limit)
        return LimitStatus(
          kind: LimitKind(wire: l.string("kind")),
          resetsAt: l.int("resets_at").map { Date(timeIntervalSince1970: TimeInterval($0)) },
          topup: l.bool("topup") ?? false)
      },
      tryNow: f.bool("try_now") ?? false,
      agents: (f.objects("agents") ?? []).compactMap { item in
        let a = HarnessMessage.Fields(item)
        guard let session = a.string("session"), let microspace = a.string("microspace"),
          let stamp = a.string("stamp")
        else { return nil }
        return HarnessPushAgent(session: session, microspace: microspace, stamp: stamp)
      },
      ended: f.bool("ended") ?? false)
  }

  /// The gates a cold-resume action answers: every entry of `gates`, else the one gate.
  public var coldGates: [HarnessPushGate] {
    gates.isEmpty ? (gate.map { [$0] } ?? []) : gates
  }

  /// The `decide`s a button sends: one per gate for Compact first, Send and Not now; none for
  /// Try now. An app sends each with `HarnessClient.decide(session:ask:choice:)`.
  public func answers(for action: HarnessPushAction) -> [HarnessChoiceAnswer] {
    guard let choice = action.choiceID else { return [] }
    return coldGates.map { HarnessChoiceAnswer(session: $0.session, ask: $0.ask, choice: choice) }
  }

  /// The payloads Try now sends: one `resume-go` per agent, for the resume session's
  /// `input` (once the app has started the resume session with `HarnessClient.startResume()`).
  /// None unless `offersTryNow`: a category's actions are fixed when it is registered, so Try
  /// now shows on every `limited` push, and a tap on one with `try_now` false (or `ended`, or
  /// no agents) sends nothing.
  public var resumeGoPayloads: [String] {
    offersTryNow ? agents.map { HarnessResumeInput.go($0.target).payload } : []
  }

  /// The requests Try now sends to the resume session `resumeSession`: an `input` with each
  /// of `resumeGoPayloads`.
  public func resumeGoRequests(resumeSession: HarnessSessionID) -> [HarnessRequest] {
    resumeGoPayloads.map { .input(session: resumeSession, payload: $0) }
  }

  /// Whether Try now is on this push: it says so, the limit hasn't lifted and agents are named.
  public var offersTryNow: Bool { tryNow && !ended && !agents.isEmpty }
}
