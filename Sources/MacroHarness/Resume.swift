import Foundation
import MacsSharedCore

// The `resume` session kind's frames (fx-microprotocol 5.7.0, `docs/resume-queue.md`;
// fixture `docs/fixtures/resume-session.jsonl`): the queue the harness works through after
// a relaunch, to start again the agents that were running (arch's
// `docs/resume-after-relaunch-design.md`). The harness serves the kind itself: there is no
// process, and no payload at `start`. The words a front end shows, and which buttons are
// on, are in ResumeWords.swift; the model a window holds is `ResumeQueue`.
//
// Every enum here reads a value it doesn't know as its `unknown` or `other` case, and every
// record that doesn't decode costs only itself: the wire is additive.

extension HarnessKind {
  /// The resume session, at the macrospace root (`resumeLocation`); one per harness, a
  /// second `start` joins it. Its traffic is `HarnessResumeEvent` and `HarnessResumeInput`.
  /// Listed in `hello.kinds` since fx-microprotocol 5.7.0.
  public static let resume = "resume"

  /// The only location a resume session starts at: the macrospace root. The queue is the
  /// harness's, not a microspace's.
  public static let resumeLocation = "."
}

extension HarnessClient {
  /// Starts the resume session, or joins the one running (`attached`): `start` with kind
  /// `resume` at `.`, and no payload.
  public func startResume() async -> Result<HarnessSessionStart, HarnessCallFailure> {
    await startSession(kind: HarnessKind.resume, location: HarnessKind.resumeLocation)
  }
}

/// The queue as a whole.
public enum ResumeQueueState: String, Equatable, Hashable, Sendable {
  /// Entries start as the harness's pacing allows.
  case running
  /// The user paused it (`resume-pause`): nothing new starts, and what is starting carries on.
  case paused
  /// Nothing starts, for the snapshot's `reason`.
  case held
  /// A state this build doesn't know.
  case unknown

  init(wire: String?) { self = wire.flatMap(Self.init(rawValue:)) ?? .unknown }
}

/// Why the queue, or one entry of it, is held. The queue's are `ask`, `rejected` and `load`;
/// an entry's are those and the rest. What clears each is in `clearedByResumeNow` and
/// `canStartAlone` (ResumeWords.swift).
public enum ResumeHoldReason: String, Equatable, Hashable, Sendable {
  /// `[harness] resume = "ask"`: everything waits for `resume-go`, which clears it.
  case ask
  /// A usage window is `rejected`: held until `resets_at`; `resume-go` doesn't clear it.
  case rejected
  /// The machine's load is over its limit: held until it falls; `resume-go` doesn't clear it.
  case load
  /// The entry's microspace is at its cap of active agents.
  case cap
  /// The entry is a limited agent out of credit, or at a spending cap with no reset (fx-microprotocol
  /// 6.6.0): nothing lifts it by itself; only a `resume-go` naming it (Try now, after a top-up)
  /// or a line the user types does. A window's limit is `rejected`, with the entry's `resets_at`.
  case credit
  /// The entry's last work is older than the age limit.
  case age
  /// The entry was cut off twice running without finishing a turn between.
  case crashLoop = "crash-loop"
  /// Another process holds the entry's conversation.
  case locked
  /// A folder on the way to the entry's mail is a link, which Macromail won't follow
  /// (fx-microprotocol 6.15.0, wire `linked-folder`): held until the link is gone.
  case linkedFolder = "linked-folder"
  /// The pacer gives no free slot (fx-microprotocol 7.20.0, wire `pacer`): sent only as the
  /// queue's own reason while it is held, never an entry's; it lifts when a slot frees.
  case pacer
  /// A reason this build doesn't know (or `usage`, which a harness no longer sends).
  case other

  init(wire: String?) { self = wire.flatMap(Self.init(rawValue:)) ?? .other }
}

/// How the queue paces itself while running: a note for the strip, not a hold.
public enum ResumePace: String, Equatable, Hashable, Sendable {
  /// One entry starts at a time. Before fx-microprotocol 6.16.0 a usage window was at 80% or
  /// over; with a harness that runs the pacer (`docs/pacing.md`) it has one free slot.
  case single
  /// The pacer has more than one free slot, but fewer than the queue's own cap, so the queue
  /// starts that many at a time (since 6.16.0; an older reader reads it as `other`).
  case paced
  /// A pace this build doesn't know.
  case other

  init(wire: String?) { self = wire.flatMap(Self.init(rawValue:)) ?? .other }
}

/// Why an entry is in the queue.
public enum ResumeWhy: String, Equatable, Hashable, Sendable {
  /// It was at work when the last harness went down.
  case midTurn = "mid-turn"
  /// It is a standing agent (e.g. a comms agent) that always comes back.
  case standing
  /// It is limited (fx-microprotocol 6.6.0): a usage window, credit or a cap stopped it, and its
  /// cut turn comes back when the limit lifts. Held for `rejected` (a window, with `resets_at`)
  /// or `credit`.
  case limited
  /// It had shells running when the last harness went down (fx-microprotocol 8.4.0): they
  /// start again with it; `ResumeEntry.shells` names them.
  case shells
  /// A reason this build doesn't know.
  case other

  init(wire: String?) { self = wire.flatMap(Self.init(rawValue:)) ?? .other }
}

/// Where an entry is.
public enum ResumeEntryState: String, Equatable, Hashable, Sendable {
  /// Waiting its turn.
  case queued
  /// Started, and not yet at the end of its turn, a gate or a failure.
  case starting
  /// Kept from starting, for its `reason`.
  case held
  /// The user skipped it: not resumed, still listed until the queue is done.
  case skipped
  /// MICA could not start it (`detail` has its words): not resumed, still listed until the
  /// queue is done.
  case failed
  /// A state this build doesn't know.
  case unknown

  init(wire: String?) { self = wire.flatMap(Self.init(rawValue:)) ?? .unknown }
}

/// A conversation, as a request names it: an entry's `microspace` (relative to the macrospace
/// root, `.` for the root) and `stamp`.
public struct ResumeTarget: Equatable, Hashable, Sendable {
  public var microspace: String
  public var stamp: String

  public init(microspace: String, stamp: String) {
    self.microspace = microspace
    self.stamp = stamp
  }
}

/// One conversation in the queue.
public struct ResumeEntry: Equatable, Hashable, Sendable, Identifiable {
  public var microspace: String
  public var stamp: String
  /// The conversation's name, when it has one.
  public var name: String?
  /// Its macromail address, `CODE/NAME`, when it has one.
  public var address: String?
  public var why: ResumeWhy
  public var state: ResumeEntryState
  /// With `held`, why; nil otherwise.
  public var reason: ResumeHoldReason?
  /// With `failed`, MICA's words for why it did not start; nil otherwise.
  public var detail: String?
  /// When the agent was last known to be at work, like `2026-11-20 09:08:12+11:00`; nil when
  /// not known.
  public var since: String?
  /// With a `limited` entry held for `rejected`, when the window resets (epoch seconds); nil
  /// otherwise. Falls back to the queue's own (`ResumeSnapshot.resetsAt`) in the words.
  public var resetsAt: Int?
  /// With a `limited` entry, the Claude account the limit was hit on (mitp 6.22.0); nil when
  /// unknown.
  public var account: String?
  /// With a `shells` entry (mitp 8.4.0), the labels of the shells that start again; empty
  /// otherwise.
  public var shells: [String]

  /// What a request names it by.
  public var target: ResumeTarget { ResumeTarget(microspace: microspace, stamp: stamp) }

  /// Stable across snapshots: the conversation, by where it lives and its stamp.
  public var id: String { "\(microspace)|\(stamp)" }

  /// What a row calls it: its name, else its address, else its stamp.
  public var displayName: String {
    if let name, !name.isEmpty { return name }
    if let address, !address.isEmpty { return address }
    return stamp
  }

  public init(
    microspace: String, stamp: String, name: String? = nil, address: String? = nil,
    why: ResumeWhy = .midTurn, state: ResumeEntryState = .queued, reason: ResumeHoldReason? = nil,
    detail: String? = nil, since: String? = nil, resetsAt: Int? = nil,
    account: String? = nil, shells: [String] = []
  ) {
    self.account = account
    self.shells = shells
    self.microspace = microspace
    self.stamp = stamp
    self.name = name
    self.address = address
    self.why = why
    self.state = state
    self.reason = reason
    self.detail = detail
    self.since = since
    self.resetsAt = resetsAt
  }

  /// The entry in a decoded JSON object; nil without a string `microspace` and `stamp`.
  init?(object: [String: Any]) {
    guard let microspace = object["microspace"] as? String, let stamp = object["stamp"] as? String
    else { return nil }
    self.init(
      microspace: microspace, stamp: stamp,
      name: object["name"] as? String, address: object["address"] as? String,
      why: ResumeWhy(wire: object["why"] as? String),
      state: ResumeEntryState(wire: object["state"] as? String),
      reason: (object["reason"] as? String).map { ResumeHoldReason(wire: $0) },
      detail: object["detail"] as? String, since: object["since"] as? String,
      resetsAt: (object["resets_at"] as? NSNumber)?.intValue,
      account: UntrustedText.display(object["account"] as? String),
      shells: (object["shells"] as? [Any] ?? []).compactMap {
        UntrustedText.display($0 as? String)
      })
  }
}

/// An agent this relaunch brought back (mitp 8.16.0's `resumed` list), as a done queue can
/// still say what it did.
public struct ResumedAgent: Equatable, Hashable, Sendable, Identifiable {
  public var microspace: String
  public var stamp: String
  /// The conversation's name; nil when it has none.
  public var name: String?
  /// Its macromail address, `CODE/NAME`; nil when it has none.
  public var address: String?
  /// Why it was in the queue.
  public var why: ResumeWhy

  public var id: String { "\(microspace)|\(stamp)" }

  /// What a row calls it: its name, else its address, else its stamp.
  public var displayName: String { name ?? address ?? stamp }

  public init(
    microspace: String, stamp: String, name: String? = nil, address: String? = nil,
    why: ResumeWhy = .midTurn
  ) {
    self.microspace = microspace
    self.stamp = stamp
    self.name = name
    self.address = address
    self.why = why
  }

  /// Nil without a string `microspace` and `stamp`; an empty or odd `name` or `address` reads
  /// as nil, and their text is untrusted.
  init?(object: [String: Any]) {
    guard let microspace = object["microspace"] as? String, let stamp = object["stamp"] as? String
    else { return nil }
    self.init(
      microspace: microspace, stamp: stamp,
      name: UntrustedText.display(object["name"] as? String),
      address: UntrustedText.display(object["address"] as? String),
      why: ResumeWhy(wire: object["why"] as? String))
  }
}

/// The whole queue, as the harness last said it. Whole snapshots, never deltas: a front end
/// replaces what it holds.
public struct ResumeSnapshot: Equatable, Sendable {
  public var state: ResumeQueueState
  /// With `held`, why: `ask`, `rejected` or `load`.
  public var reason: ResumeHoldReason?
  /// With a `rejected` hold, when the window resets (epoch seconds).
  public var resetsAt: Int?
  /// How the queue paces itself, when it is not at full pace.
  public var pace: ResumePace?
  /// The queue in the order it runs; empty when there is nothing to resume or the queue is
  /// done, and then a front end drops its strip.
  public var entries: [ResumeEntry]
  /// The agents this relaunch brought back, oldest first (the latest 50); it stays on every
  /// snapshot, the done one included. Empty when none, or from an older harness. "Nothing to
  /// resume" is true only when this is empty too.
  public var resumed: [ResumedAgent]

  public init(
    state: ResumeQueueState = .running, reason: ResumeHoldReason? = nil, resetsAt: Int? = nil,
    pace: ResumePace? = nil, entries: [ResumeEntry] = [], resumed: [ResumedAgent] = []
  ) {
    self.resumed = resumed
    self.state = state
    self.reason = reason
    self.resetsAt = resetsAt
    self.pace = pace
    self.entries = entries
  }

  /// The empty snapshot, running: nothing to resume, or the queue is done.
  public static let empty = ResumeSnapshot()

  /// The snapshot in a `resume-queue` event's payload (JSON text); nil when it isn't a
  /// `resume-queue` frame. An entry that doesn't decode (no `microspace` or `stamp`) is
  /// skipped, not the whole snapshot; `entries` absent reads as empty.
  public init?(payload: String) {
    guard let data = payload.data(using: .utf8),
      let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    else { return nil }
    self.init(object: object)
  }

  /// The snapshot in an already parsed payload; nil when its `type` isn't `resume-queue`.
  init?(object: [String: Any]) {
    guard object["type"] as? String == "resume-queue" else { return nil }
    let entries = (object["entries"] as? [Any] ?? []).compactMap { element in
      (element as? [String: Any]).flatMap(ResumeEntry.init(object:))
    }
    self.init(
      state: ResumeQueueState(wire: object["state"] as? String),
      reason: (object["reason"] as? String).map { ResumeHoldReason(wire: $0) },
      resetsAt: (object["resets_at"] as? NSNumber)?.intValue,
      pace: (object["pace"] as? String).map { ResumePace(wire: $0) },
      entries: entries,
      resumed: (object["resumed"] as? [Any] ?? []).compactMap { element in
        (element as? [String: Any]).flatMap(ResumedAgent.init(object:))
      })
  }
}

/// One line of a resume session's traffic, to its watchers (an `event`'s payload).
public enum HarnessResumeEvent: Equatable, Sendable {
  /// The whole queue: sent on attach (to that watcher alone) and to every watcher whenever
  /// it changes. An empty one means nothing to resume, or the queue is done.
  case queue(ResumeSnapshot)
  /// A type this client doesn't know: skipped.
  case unknown(type: String)

  /// The event in `payload` (an `event`'s payload, as JSON text); nil when it isn't a JSON
  /// object with a string `type`.
  public init?(payload: String) {
    guard let data = payload.data(using: .utf8),
      let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      let type = object["type"] as? String
    else { return nil }
    if let snapshot = ResumeSnapshot(object: object) {
      self = .queue(snapshot)
    } else {
      self = .unknown(type: type)
    }
  }
}

/// One input to a resume session, from a watcher (an `input`'s payload). The answer to each
/// is the next snapshot, to every watcher.
public enum HarnessResumeInput: Equatable, Sendable {
  /// Nothing new starts; what is starting carries on.
  case pause
  /// Without a target: clears a pause and an `ask` hold, and nothing else (entries held for
  /// `cap`, `age`, `crash-loop` or `locked`, and a `rejected` or `load` hold, stay). With one:
  /// starts that entry whatever it was held for, and leaves the queue's state alone.
  case go(ResumeTarget? = nil)
  /// Starts every held entry the queue can (mitp 8.32.0, `resume-go` with `all`): also clears a
  /// pause and the `ask` hold. The heat, the pacer and the cap still wait. Send it only when
  /// the harness offers `HarnessFeature.resumeGoAll`: an older one does a bare go.
  case goAll
  /// Skips one conversation: it is not resumed, and stays listed until the queue is done.
  case skip(ResumeTarget)
  /// Skips every entry not yet started.
  case skipAll

  /// The payload as JSON text, for `HarnessRequest.input`: `{"type":"resume-pause"}`,
  /// `{"type":"resume-go"}` (with `microspace` and `stamp` for one entry, or `all`),
  /// `{"type":"resume-skip","microspace":…,"stamp":…}` or `{"type":"resume-skip","all":true}`
  /// (exactly one form, as the harness insists).
  public var payload: String {
    switch self {
    case .pause:
      return HarnessJSON.line(["type": "resume-pause"])
    case .go(let target?):
      return HarnessJSON.line(
        ["type": "resume-go", "microspace": target.microspace, "stamp": target.stamp])
    case .go(nil):
      return HarnessJSON.line(["type": "resume-go"])
    case .goAll:
      return HarnessJSON.line(["type": "resume-go", "all": true])
    case .skip(let target):
      return HarnessJSON.line(
        ["type": "resume-skip", "microspace": target.microspace, "stamp": target.stamp])
    case .skipAll:
      return HarnessJSON.line(["type": "resume-skip", "all": true])
    }
  }
}
