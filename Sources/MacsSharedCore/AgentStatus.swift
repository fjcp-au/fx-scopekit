import Foundation

/// An agent's Level 3 state (agent and worker states design, fx-agents-arch
/// `docs/2026-12-01-agent-states-design.md`, "The Level 3 states"): the token maha sends as
/// `status` on a summary, a `list-agents` entry and a `conversations` item, with its name,
/// Level 2 and 1, whether mail wakes it, whether it waits on the human, and its row icon.
/// The one table, so both apps draw and say the same.
///
/// - The output spin is the apps': a `spinning` input turns Waiting on AI into AI output; Tool
///   running keeps its name (`displayName(spinning:)`); the icon's kicks do the turning.
/// - Compacting (mitp 7.15.0) looks like Waiting on AI; an older maha never sends it.
/// - A token this build doesn't know is `.unknown`; an absent one is nil (`from(_:)`).
/// - The looks follow "The rule for the looks" (item 112312): blue pulsing starts, a still disc
///   says a hold, a pulsing blue icon with a stop or ✕ disc shuts down, green is working. A disc
///   never moves (the layer pulses the shape behind it).
/// - Held is the name of the stop mark `stopped` (the cases and tokens keep `stopped`: the wire
///   and the tools are item 111838's).
public enum AgentStatus: String, Sendable, Hashable, CaseIterable {
  case exiting
  case restarting
  case starting
  case needsApproval = "needs-approval"
  case hasQuestion = "has-question"
  case stopsAfterTurn = "stops-after-turn"
  /// The model is compacting the conversation (`title`'s `step: compacting`).
  case compacting
  /// A tool call runs (not only a shell): shown "Tool running", the token unchanged.
  case waitingOnWorker = "waiting-on-worker"
  case waitingOnAI = "waiting-on-ai"
  case activeElsewhere = "active-elsewhere"
  case failed
  case stoppedHasMail = "stopped-has-mail"
  case stopped
  case pausedTillReset = "paused-till-reset"
  case pausedForCredit = "paused-for-credit"
  case pausedByPacer = "paused-by-pacer"
  case asleep
  case idle
  case exited
  case inactive
  /// A token this build doesn't know.
  case unknown

  /// The status of a wire token; any word this build doesn't know is `.unknown`.
  public init(token: String) {
    self = Self(rawValue: token) ?? .unknown
  }

  /// The wire token.
  public var token: String { rawValue }

  /// The status in a decoded JSON object's `status`: nil when absent or not a string.
  public static func from(_ object: [String: Any]) -> AgentStatus? {
    (object["status"] as? String).map(AgentStatus.init(token:))
  }

  // MARK: The table

  /// The Level 3 name. With `spinning`, Waiting on AI says "AI output"; Tool running
  /// keeps its name.
  public func displayName(spinning: Bool = false) -> String {
    switch self {
    case .exiting: "Exiting"
    case .restarting: "Restarting"
    case .starting: "Starting"
    case .needsApproval: "Needs approval"
    case .hasQuestion: "Has a question"
    case .stopsAfterTurn: "Holding after turn"
    case .compacting: "Compacting"
    case .waitingOnWorker: "Tool running"
    case .waitingOnAI: spinning ? "AI output" : "Waiting on AI"
    case .activeElsewhere: "Active elsewhere"
    case .failed: "Failed"
    case .stoppedHasMail: "Held (has mail)"
    case .stopped: "Held"
    case .pausedTillReset: "Paused till reset"
    case .pausedForCredit: "Paused for credit"
    case .pausedByPacer: "Paused by pacer"
    case .asleep: "Asleep"
    case .idle: "Idle"
    case .exited: "Exited"
    case .inactive: "Inactive"
    case .unknown: "Unknown"
    }
  }

  /// The Level 3 name, as a still row says it.
  public var name: String { displayName(spinning: false) }

  /// The Level 3 name with the open call (item 114832): Tool running says which call, "Tool
  /// running: NAME", or "Tool running: NAME and N more"; every other state, and Tool running
  /// with no `openCall`, says `displayName(spinning:)`. Spinning changes nothing for Tool running.
  public func displayName(spinning: Bool = false, openCall: OpenCall?) -> String {
    guard self == .waitingOnWorker, let openCall else { return displayName(spinning: spinning) }
    return "\(displayName(spinning: spinning)): \(openCall.namePart)"
  }

  /// The words of a working line (the transcript's, the agent screen's): "Running NAME…",
  /// "Running NAME and N more…", else "Running a tool…". One function, so both apps say the same.
  public static func workingWords(openCall: OpenCall?) -> String {
    guard let openCall else { return "Running a tool…" }
    return "Running \(openCall.namePart)…"
  }

  /// Level 2. Held, and Held (has mail), are Resting while a session runs and Off with
  /// none (`sessionRuns`).
  public func level2(sessionRuns: Bool = true) -> StateLevel2 {
    switch self {
    case .exiting: .windingDown
    case .restarting, .starting: .waking
    case .needsApproval, .hasQuestion, .pausedForCredit: .waitingOnYou
    case .stopsAfterTurn, .compacting, .waitingOnWorker, .waitingOnAI: .working
    case .activeElsewhere, .failed, .exited, .inactive: .off
    case .stoppedHasMail, .stopped: sessionRuns ? .resting : .off
    case .pausedTillReset, .pausedByPacer, .asleep, .idle: .resting
    case .unknown: .unknown
    }
  }

  /// Whether the agent is idle for the Active filter's "Show Idle Agents" (003050): in the
  /// Resting group (Idle, Asleep, Paused by pacer, Paused till reset, Held with a session)
  /// and not waiting on the user (Paused for credit does; Held with mail waits for a carry-on).
  public func isIdle(sessionRuns: Bool = true) -> Bool {
    level2(sessionRuns: sessionRuns) == .resting && !waitingOnYou
  }

  /// Level 1: Off for the Off group, Unknown for Unknown, On for the rest.
  public func level1(sessionRuns: Bool = true) -> StateLevel1 {
    level2(sessionRuns: sessionRuns).level1
  }

  /// Whether mail wakes an agent in this state.
  public var mailWakes: MailWake {
    switch self {
    case .inactive, .exited, .failed, .idle, .asleep: .yes
    case .activeElsewhere, .pausedByPacer, .pausedTillReset, .stopped, .stoppedHasMail,
      .needsApproval, .hasQuestion, .pausedForCredit:
      .no
    case .starting, .restarting, .waitingOnAI, .compacting, .waitingOnWorker, .stopsAfterTurn:
      .notApplicable
    case .exiting: .later
    case .unknown: .unknown
    }
  }

  /// The extra line a help tag adds under the state's name; nil when it has none. Inactive: mail
  /// starts the agent, a reminder doesn't (140744).
  public var helpWords: String? {
    switch self {
    case .inactive: "Starts on mail, not on reminders"
    default: nil
    }
  }

  /// Whether the agent waits on the human: what is dark red.
  public var waitingOnYou: Bool {
    switch self {
    case .failed, .needsApproval, .hasQuestion, .pausedForCredit, .unknown: true
    default: false
    }
  }

  /// The row icon. `sessionRuns` false draws Held and Held (has mail) as outlines (Held with no
  /// session); `inToolCall` only matters to Holding after turn, which moves as the working state under it.
  /// Waiting on AI and AI output look the same here: kicks from the output turn the sparkle.
  public func look(sessionRuns: Bool = true, inToolCall: Bool = false) -> RowIconLook {
    switch self {
    case .inactive: Self.sparkle(.ended, .outline)
    case .activeElsewhere: Self.sparkle(.ended, .outline, .bare("lock.fill", .ended, scale: 1.3))
    case .exited: Self.sparkle(.ended, .outline, .disc("xmark", .ended, scale: 1.3))
    case .failed:
      Self.sparkle(.needsYou, .outline, .disc("exclamationmark", .needsYou, scale: 1.3))
    case .starting, .restarting: Self.sparkle(.idle, motion: .pulse)
    case .idle: Self.sparkle(.idle)
    case .asleep: Self.sparkle(.idle, .solid, .disc("moon.fill", .idle))
    case .pausedByPacer: Self.sparkle(.idle, .solid, .bare("tortoise.fill", .idle))
    case .pausedTillReset: Self.sparkle(.idle, .solid, .disc("clock", .idle))
    case .stopped, .stoppedHasMail:
      Self.sparkle(.idle, sessionRuns ? .solid : .outline, .disc("pause", .idle, scale: 1.3))
    case .waitingOnAI, .compacting: Self.sparkle(.working, motion: .pulse)
    case .waitingOnWorker: Self.sparkle(.working, motion: .tick)
    case .stopsAfterTurn:
      Self.sparkle(
        .working, .solid, .disc("pause", .working, scale: 1.3),
        motion: inToolCall ? .tick : .pulse)
    case .needsApproval:
      Self.sparkle(.needsYou, .solid, .bare("hand.raised.fill", .needsYou, scale: 1.25))
    case .hasQuestion:
      Self.sparkle(.needsYou, .solid, .disc("questionmark", .needsYou, scale: 1.3))
    case .pausedForCredit:
      Self.sparkle(.needsYou, .solid, .disc("dollarsign", .needsYou, scale: 1.3))
    case .exiting:
      Self.sparkle(.idle, .solid, .disc("xmark", .idle, scale: 1.3), motion: .pulse)
    case .unknown: Self.sparkle(.needsYou, .outline)
    }
  }

  private static func sparkle(
    _ tone: StatusTone, _ fill: RowIconLook.Fill = .solid, _ badge: RowIconLook.Badge? = nil,
    motion: RowIconLook.Motion = .still
  ) -> RowIconLook {
    RowIconLook(shape: .sparkle, tone: tone, fill: fill, badge: badge, motion: motion)
  }

  // MARK: The fallback

  /// The status worked out from today's fields, by the design's rule (top to bottom, the first
  /// match wins), for a maha that sends no `status`.
  ///
  /// - `harnessState` and `activity` are the summary's `state` and `activity`; no `state` is
  ///   Starting.
  /// - `ending` is a file agent's `agent_ending`; it wins over the state.
  /// - A stop that has `stopped` applies only to an agent at its prompt (idle, limited, asleep).
  /// - `mail` is the count of its routed mail, for Stopped (has mail).
  /// - A `limited` state is Paused till reset for a window, and Paused for credit for any
  ///   other kind, or none; with `held` it is Paused by pacer, ahead of both.
  public init(
    harnessState state: String?, activity: String? = nil, held: PaceHold? = nil,
    stop: AgentStop? = nil, limit: LimitStatus? = nil, tool: Bool = false, mail: Int? = nil,
    ending: RowIconLook.Ending? = nil
  ) {
    switch ending {
    case .stopping?:
      self = .exiting
      return
    case .restarting?:
      self = .restarting
      return
    case nil: break
    }
    let stopped = stop?.state == .stopped
    let hasMail = (mail ?? 0) > 0
    switch state {
    case "approval": self = .needsApproval
    case "waiting": self = .hasQuestion
    case "working":
      if stop?.state == .pending {
        self = .stopsAfterTurn
      } else {
        self = tool ? .waitingOnWorker : .waitingOnAI
      }
    case "limited", "idle", "paused":
      if stopped {
        self = hasMail ? .stoppedHasMail : .stopped
      } else if state == "limited" {
        // A window-limited row past its reset, whose try the pacer holds, reads Paused by
        // pacer; maha sends `held` on a limited row for a window limit only.
        let byLimit: AgentStatus = limit?.kind == .window ? .pausedTillReset : .pausedForCredit
        self = held == .pace ? .pausedByPacer : byLimit
      } else if state == "paused" {
        self = .asleep
      } else {
        self = held == .pace ? .pausedByPacer : .idle
      }
    default:
      self = state == nil ? .starting : .unknown
    }
  }

  /// The status of an agent with no session here, from what the app knows: `.elsewhere`,
  /// `.exited`, `.failed` and `.inactive` (`SessionStatusKind`), and a stop (Stopped, or
  /// Stopped (has mail) with `mail`). Failed wins over a stop, as the design says.
  public init(noSession kind: SessionStatusKind, stop: AgentStop? = nil, mail: Int? = nil) {
    switch kind {
    case .failed: self = .failed
    case .elsewhere: self = .activeElsewhere
    default:
      if stop?.state == .stopped {
        self = (mail ?? 0) > 0 ? .stoppedHasMail : .stopped
      } else {
        self = kind == .exited ? .exited : .inactive
      }
    }
  }
}

/// The oldest open tool call of an agent whose state is Tool running (`open_call` on a summary,
/// item 114832; sent only beside `tool: true`): the words name it, and a click reveals its row
/// (`CallReveal(callID:)`).
public struct OpenCall: Equatable, Hashable, Sendable {
  /// The tool's name, kebab-case (`release-gate`).
  public let tool: String
  /// The call's id, for the reveal.
  public let call: String
  /// How many other calls are open; 0 when none.
  public let more: Int

  /// The longest tool name or call id maha sends (its `SUMMARY_TEXT_MAX`, 200). A call id is
  /// kept whole or not at all: the reveal matches it to a transcript row exactly.
  public static let textMax = 200

  public init(tool: String, call: String, more: Int = 0) {
    self.tool = tool
    self.call = call
    self.more = more
  }

  /// "NAME", or "NAME and N more".
  public var namePart: String { more > 0 ? "\(tool) and \(more) more" : tool }

  /// Whether `name` is a tool name a reader shows: lower-case letters, digits and hyphens, at
  /// most `textMax` characters.
  public static func isValidTool(_ name: String) -> Bool {
    !name.isEmpty && name.count <= textMax
      && name.unicodeScalars.allSatisfy {
        ($0.value >= 0x61 && $0.value <= 0x7A) || ($0.value >= 0x30 && $0.value <= 0x39)
          || $0 == "-"
      }
  }
}
