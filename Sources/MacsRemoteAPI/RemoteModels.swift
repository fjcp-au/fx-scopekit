import Foundation

// The transcript's wire shapes, which the iPhone app (fx-isoscope) draws a harness
// session's transcript in (its `RemoteTranscript+Mica.swift` maps MICA's entries to
// them). They began as the Mac's publish API, which went in v1.34.0 with the phone's
// publish path; these are what the phone still uses. Foundation only: this target
// builds for macOS, iOS and Linux.

/// A protocol session's transcript: the `/transcript` payload (v1.16). What the Mac's
/// transcript view shows, as data — the entries, and what MICA is waiting for.
public struct RemoteTranscript: Equatable, Sendable, Codable {
  /// The last entries, oldest first.
  public var entries: [RemoteEntry]
  /// What MICA is waiting for; nil while it works (or once it has ended).
  public var gate: RemoteGate?
  public var isRunning: Bool
  /// MICA's activity: "idle", "working", "approval", "question", "away" (strings, so a
  /// newer word still decodes).
  public var activity: String?
  /// How full the model's context is, 0–100, from MICA's last prompt.
  public var contextPercent: Int?
  public var provider: String?
  public var conversation: String?
  public var micaVersion: String?
  /// The working arc's decay state (v1.22.19+ Macs): the thinking dots' times and the
  /// banked travel, on the clock MacsSharedCore's `SpinnerPhysics` asks (`now` —
  /// timeIntervalSinceReferenceDate). Nil from older Macs: the phone falls back to
  /// the indeterminate spinner.
  public var spinnerDots: [Double]?
  public var spinnerBanked: Double?

  public init(
    entries: [RemoteEntry], gate: RemoteGate? = nil, isRunning: Bool, activity: String? = nil,
    contextPercent: Int? = nil, provider: String? = nil, conversation: String? = nil,
    micaVersion: String? = nil, spinnerDots: [Double]? = nil, spinnerBanked: Double? = nil
  ) {
    self.entries = entries
    self.gate = gate
    self.isRunning = isRunning
    self.activity = activity
    self.contextPercent = contextPercent
    self.provider = provider
    self.conversation = conversation
    self.micaVersion = micaVersion
    self.spinnerDots = spinnerDots
    self.spinnerBanked = spinnerBanked
  }

  /// MICA isn't waiting on the human: starting up or mid-turn.
  public var isWorking: Bool { isRunning && gate == nil }
}

/// One transcript entry. Flat, with the fields its `kind` uses, so a kind a newer Mac adds
/// still decodes (and shows as its `text`) in an older app.
public struct RemoteEntry: Equatable, Hashable, Sendable, Codable, Identifiable {
  /// Stable for the session, increasing: the list's identity.
  public var id: Int
  /// See `Kind`; a string on the wire.
  public var kind: String
  /// The entry's text: an answer, a notice, a submission, a status line — or, for a
  /// tool, its first argument line; for progress, the opening text.
  public var text: String
  /// Notices: "harness" or "plain".
  public var voice: String?
  /// Tools: the name, the full arguments, "plain"/"stop"/"warn", and the log lines.
  public var name: String?
  public var args: String?
  public var attention: String?
  public var log: [String]?
  /// `$`/`$$` lines: the command, whether it's `$$`, its output so far (ANSI stripped)
  /// and its exit code once it ends.
  public var command: String?
  public var shared: Bool?
  public var output: String?
  public var code: Int?
  /// Progress: the text that completed the line, once it has.
  public var done: String?
  /// Notices: "info", "warning" or "error" as MICA stated it (4 Nov); nil when it
  /// didn't (a replayed notice, an older MICA or Mac), and the client guesses from the
  /// text (`MacsShared.NoticeStyle.isProblem`).
  public var severity: String?
  /// Tools: the call's full arguments as the model sent them (4 Nov), where `args` is
  /// MICA's one-line banner summary. nil when MICA sent none (an older MICA or Mac).
  /// The phone doesn't draw them yet.
  public var arguments: [String: RemoteJSONValue]?

  public init(
    id: Int, kind: String, text: String = "", voice: String? = nil, name: String? = nil,
    args: String? = nil, attention: String? = nil, log: [String]? = nil,
    command: String? = nil, shared: Bool? = nil, output: String? = nil, code: Int? = nil,
    done: String? = nil, severity: String? = nil, arguments: [String: RemoteJSONValue]? = nil
  ) {
    self.id = id
    self.kind = kind
    self.text = text
    self.voice = voice
    self.name = name
    self.args = args
    self.attention = attention
    self.log = log
    self.command = command
    self.shared = shared
    self.output = output
    self.code = code
    self.done = done
    self.severity = severity
    self.arguments = arguments
  }

  /// The kinds this build knows.
  public enum Kind: String, Sendable, CaseIterable {
    /// What the human sent at the prompt or as a question's answer.
    case submission
    /// The human's answer to an approval, as a label ("Approved: fine").
    case decision
    case answer
    case notice
    case tool
    case progress
    case shell
    /// Stdout text that wasn't protocol.
    case stray
    /// A stderr line.
    case diagnostic
    /// MACS speaking for itself: "MICA ended.", "Interrupted."
    case status
    /// The divider between a reopen's saved history and the live transcript.
    case historyEnd
  }

  /// `kind` as a known word, or nil for one this build doesn't know.
  public var knownKind: Kind? { Kind(rawValue: kind) }
}

/// What MICA is blocked on in a protocol session.
public struct RemoteGate: Equatable, Hashable, Sendable, Codable {
  /// "prompt", "approve" or "reply".
  public var kind: String
  /// Approvals: the command, and its full arguments (may be empty).
  public var command: String?
  public var detail: String?
  /// Questions: MICA's question.
  public var request: String?
  /// Approvals: nil when the read pass (`r`) is not offered at this prompt; a host when it
  /// is, or empty when it is offered with no host to name (fx-microprotocol's `docs/read-pass-answer.md`). Absent and empty are different; omitted from the JSON when nil, as before. Since 6.16.0.
  public var readPassHost: String?

  public init(
    kind: String, command: String? = nil, detail: String? = nil, request: String? = nil,
    readPassHost: String? = nil
  ) {
    self.kind = kind
    self.command = command
    self.detail = detail
    self.request = request
    self.readPassHost = readPassHost
  }

  public static let prompt = RemoteGate(kind: "prompt")

  public static func approve(
    command: String, detail: String, readPassHost: String? = nil
  ) -> RemoteGate {
    RemoteGate(kind: "approve", command: command, detail: detail, readPassHost: readPassHost)
  }

  public static func reply(request: String) -> RemoteGate {
    RemoteGate(kind: "reply", request: request)
  }

  public var isPrompt: Bool { kind == "prompt" }
  public var isApproval: Bool { kind == "approve" }
  public var isQuestion: Bool { kind == "reply" }
}
