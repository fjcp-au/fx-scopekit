import Foundation

/// What a session row is doing, as both apps colour it (the user, 7 Nov): one table, so the
/// Mac's sidebar and the phone can't drift apart. Ordered by urgency, most urgent first:
/// waiting on the human (an approval, then a question), then a usage limit (a top-up may be
/// the human's to do), then a failure, then work in
/// progress (working, starting), then the quieter live states (asleep, which the human
/// typed, `paused` on the wire; idle), then a state word from a newer Mac, then the ended
/// and the unopened.
/// A row with sub-items (a folder, a microspace, a macrospace) wears `mostUrgent` of
/// everything beneath it.
public enum SessionStatusKind: Int, CaseIterable, Comparable, Hashable, Sendable {
  case approval
  case waiting
  /// Stopped by a usage limit (a window, credit or a cap) and at its prompt: the cut turn
  /// comes back when it lifts, or on a top-up. The `limit` says which (`LimitStatus`).
  case limited
  /// Failed to start, or ended badly (a non-zero exit, or no exit status).
  case failed
  /// MICA mid-turn, or a shell running a command.
  case working
  case starting
  /// Idle, or limited with its window passed, and the pacer holds its next turn until a slot
  /// is free (the summary's `held`, `PaceHold`). Needs nothing from the user.
  case held
  /// Live and at its prompt (MICA or a shell).
  case idle
  /// At its prompt after a stop (the summary's `stop`, `AgentStop`): nothing starts a turn
  /// until the user carries it on. Not asleep: mail wakes an asleep agent, not a stopped one.
  case stopped
  /// Asleep (the user, 27 Nov: "asleep" is the shown word, with the glyph `moon.zzz.fill`;
  /// the case, its `paused` wire token and `StatusTone.paused` keep their names, which
  /// are stored and sent).
  case paused
  /// A state word this build doesn't know.
  case unknown
  /// Exited cleanly.
  case exited
  /// No session here; another app holds the conversation.
  case elsewhere
  /// No session anywhere.
  case inactive

  /// More urgent sorts first.
  public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

  /// The most urgent of `statuses`; nil when there are none (an empty microspace).
  public static func mostUrgent(_ statuses: some Sequence<SessionStatusKind?>) -> SessionStatusKind? {
    statuses.compactMap { $0 }.min()
  }

  /// Its colour role. Orange (`attention`) means "this needs you", and nothing else
  /// wears it.
  public var tone: StatusTone {
    switch self {
    case .approval, .waiting, .limited: .attention
    case .working: .working
    case .idle, .held: .idle
    case .paused, .stopped: .paused
    case .starting: .starting
    case .failed: .failure
    case .exited, .unknown: .ended
    case .elsewhere, .inactive: .dormant
    }
  }
}

/// A status's colour role, platform-neutral: MacsShared's `StatusTone.color` is the one
/// mapping to a SwiftUI `Color`, used by both apps.
public enum StatusTone: Hashable, Sendable, CaseIterable {
  /// Needs approval, waiting for you: orange.
  case attention
  /// Working: green.
  case working
  /// Idle at a prompt: muted blue.
  case idle
  /// Asleep (paused on the wire): the opaque idle blue.
  case paused
  /// Starting: yellow.
  case starting
  /// Failed, a non-zero exit, ended: red.
  case failure
  /// Exited cleanly (and an unknown word): the opaque idle blue, outline.
  case ended
  /// Inactive, active elsewhere: the opaque idle blue, outline.
  case dormant
  /// What waits on the human, in the agent and worker states design's dark red (12-01): every
  /// red row of `AgentStatus` and `WorkerStatus`. Not `failure`'s system red.
  case needsYou
  /// A warning that is not a state: the unsandboxed shell's triangle (unsandboxed mark design,
  /// 12-01): opaque system yellow. Not `starting`, whose name says a state.
  case caution
}

extension SessionStatusKind {
  /// The SF Symbol a row wears besides its colour: an hourglass for `limited` (fx-microprotocol
  /// 6.6.0); nil for every other status. Kept for callers that draw the rest their own way;
  /// `glyph` is the full set.
  public var symbol: String? { self == .limited ? LimitStatus.symbol : nil }

  /// The row's glyph, one set for the Mac and the phone (agent-states design, 29 Nov 2026).
  public var glyph: String {
    switch self {
    case .approval: "hand.raised.fill"
    case .waiting: "questionmark.circle.fill"
    case .limited: LimitStatus.symbol
    case .failed: "exclamationmark.triangle.fill"
    case .working: "gearshape"
    case .starting: "circle.dotted"
    case .held: "clock"
    case .idle: "circle.fill"
    case .stopped: "stop.circle"
    case .paused: "moon.zzz.fill"
    case .unknown: "circle"
    case .exited: "xmark.circle"
    case .elsewhere: "lock.circle"
    case .inactive: "circle"
    }
  }

  /// The row's words, one set for the Mac and the phone. A working agent that will stop
  /// when its turn ends says so (`stopping`). A limited one says the limit's words when
  /// `limit` is known (`LimitStatus.words`). An exited one says `exitLabel` instead, which
  /// needs the code.
  public func words(
    stopping: Bool = false, limit: LimitStatus? = nil, hold: PaceHold? = nil, now: Date = Date(),
    timeZone: TimeZone = .current
  ) -> String {
    switch self {
    case .approval: "Needs approval"
    case .waiting: "Waiting for you"
    case .limited: limit?.words(now: now, timeZone: timeZone) ?? "Limited"
    case .failed: "Failed to start"
    case .working: stopping ? "Working · held after this turn" : "Working"
    case .starting: "Starting"
    case .held: hold?.words ?? "Waiting for a slot"
    case .idle: "Idle"
    case .stopped: "Held"
    case .paused: "Asleep"
    case .unknown: "Unknown"
    case .exited: "Exited"
    case .elsewhere: "Active in another app"
    case .inactive: "Inactive"
    }
  }

  /// The colour role, where a limited row's depends on its limit: orange only when the user
  /// has to act (`credit`, `cap`, a kind this build doesn't know), idle blue for a usage
  /// window that lifts by itself. With no `limit` it is orange, as before.
  public func tone(limit: LimitStatus?) -> StatusTone {
    if self == .limited, limit?.kind == .window { return .idle }
    return tone
  }

  /// The urgency with the limit known: a limited row that waits out a usage window needs
  /// nothing from the user, so it sorts between starting and held (the design's table),
  /// not above failed. Other rows rank as their raw value; a smaller rank is more urgent.
  public func rank(limit: LimitStatus?) -> Double {
    if self == .limited, limit?.kind == .window { return Double(Self.starting.rawValue) + 0.5 }
    return Double(rawValue)
  }

  /// The most urgent of the rows, each a kind and its limit; the first of equals; nil when
  /// there are none. The elements are optional, as `mostUrgent(_:)`'s are: map an array of
  /// `(kind, limit)` pairs to optionals, or pass a typed literal. A parent row's tone is `tone(limit:)` of the row this picks.
  public static func mostUrgent(
    rows: some Sequence<(kind: SessionStatusKind, limit: LimitStatus?)?>
  ) -> (kind: SessionStatusKind, limit: LimitStatus?)? {
    var best: (kind: SessionStatusKind, limit: LimitStatus?)?
    for row in rows.compactMap({ $0 }) {
      if let current = best, current.kind.rank(limit: current.limit) <= row.kind.rank(limit: row.limit) {
        continue
      }
      best = row
    }
    return best
  }

  /// Whether a working agent's turn ends in a stop: the summary's `stop` is pending.
  public static func isStopping(stop: AgentStop?) -> Bool { stop?.state == .pending }

  /// An fx-macroharness agent session's status, from its summary's `state` and `activity`
  /// (fx-macroharness 0.7.0, `docs/protocol.md`, "Summaries"; MacroHarness's
  /// `HarnessSessionSummary`), read as the Mac reads MICA's activity: the state says it
  /// (`approval`, `waiting`, `limited`, `idle`, `working`, `paused`, shown as asleep); starting
  /// before MICA has said anything (no state and no activity, as fx-macroharness 0.7.2 gives
  /// while MICA starts up); anything else is unknown. Strings rather than the summary, so
  /// this package depends on none.
  public init(harnessState state: String?, activity: String?) {
    self.init(harnessState: state, activity: activity, held: nil, stop: nil)
  }

  /// As `init(harnessState:activity:)`, with the summary's `held` and `stop` too (agent-states
  /// design). A `stopped` stop outranks `held` and the limit, and ranks below `approval` and
  /// `waiting`; it applies only to an agent at its prompt (idle, held, limited, asleep), so a
  /// running turn stays `working`. A `pending` stop changes no kind (see `isStopping(stop:)`).
  /// `held` (the summary's `paceHold`) shows on an idle agent, or a limited one whose window
  /// has passed and whose try the pacer holds (maha sends it on a limited row for a window
  /// limit only); it then reads ahead of the limit.
  public init(harnessState state: String?, activity: String?, held: PaceHold?, stop: AgentStop?) {
    self.init(base: state, activity: activity)
    switch self {
    case .idle, .limited, .paused:
      if stop?.state == .stopped {
        self = .stopped
      } else if held != nil, self == .idle || self == .limited {
        self = .held
      }
    default: break
    }
  }

  private init(base state: String?, activity: String?) {
    switch state {
    case "approval": self = .approval
    case "waiting": self = .waiting
    case "limited": self = .limited
    case "idle": self = .idle
    case "working": self = .working
    case "paused": self = .paused
    default: self = activity == nil ? .starting : .unknown
    }
  }
}

extension SessionStatusKind {
  /// An ended process's status, from its exit code (v1.30.24, backlog
  /// `20261107031539-phone-exit-code`): exit 0 is a clean exit (`.exited`); a non-zero
  /// code, or none at all (killed by a signal), is a failure (`.failed`). The one rule
  /// for both apps: the Mac's row, the phone's row from `RemoteSession.exit`, and a
  /// harness `session-ended`'s `code`.
  public init(exitCode code: Int?) {
    self = code == 0 ? .exited : .failed
  }

  /// An ended process's words, as the Mac's row shows them: "Exited" for exit 0,
  /// "Exited (1)" for a non-zero code, "Ended" for none.
  public static func exitLabel(code: Int?) -> String {
    switch code {
    case 0: "Exited"
    case let code?: "Exited (\(code))"
    case nil: "Ended"
    }
  }
}
