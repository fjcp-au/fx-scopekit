import FXLog
import Foundation

// The `audit` session kind's frames, a client for them, and the phone's anchor (UX wave 2,
// step E of the audit log; the design is fx-agents-arch's
// `docs/plans/2026-11-22-audit-log-design.md`, the wire is fx-microprotocol's
// `microprotocol::audit` and its `docs/audit-log.md`). The log is a hash chain the harness
// keeps and serves itself (no process, at location `.`); a front end asks for pages
// newest first, follows the live end, and asks for the hashes at the seqs it holds, which
// is how the phone notices the Mac's copy was altered (`AuditAnchor`).
//
// Everything here is additive and reads leniently: an entry keeps every field it came with
// (`AuditEntry.fields`), a frame of a type this client doesn't know is skipped, and an
// entry that doesn't decode costs only itself.

extension HarnessKind {
  /// The audit session, at the macrospace root (`auditLocation`); one per harness, a second
  /// `start` joins it. Its traffic is `HarnessAuditEvent` and `HarnessAuditInput`. Listed in
  /// `hello.kinds` by a harness that serves it.
  public static let audit = "audit"

  /// The only location an audit session starts at: the macrospace root. The log is the
  /// user's, not a microspace's.
  public static let auditLocation = "."
}

extension HarnessClient {
  /// Starts the audit session, or joins the one running (`attached`): `start` with kind
  /// `audit` at `.`, and no payload. On attach the harness sends a small snapshot (the
  /// chain, no entries), to that watcher alone.
  public func startAudit() async -> Result<HarnessSessionStart, HarnessCallFailure> {
    await startSession(kind: HarnessKind.audit, location: HarnessKind.auditLocation)
  }

  /// As `startAudit()`, naming the phone's install (`{"client_id":"<uuid>"}` in the start's
  /// payload, fx-microprotocol 6.1.0), so that the chain this watcher is sent carries the
  /// `nano_seq` the harness holds for it, and the phone may send `audit-nano`. A phone that
  /// leaves it out gets no `nano_seq` and sends none. A second start that joins the session
  /// is an attach of its own, with its own `client_id`.
  public func startAudit(clientID: String) async -> Result<HarnessSessionStart, HarnessCallFailure> {
    await startSession(
      kind: HarnessKind.audit, location: HarnessKind.auditLocation,
      payload: HarnessJSON.line(["client_id": clientID]))
  }
}


// MARK: Values and entries

/// One JSON value of an audit entry's own fields (`args`, a script run's record…), kept as
/// the harness sent it. Numbers are integers on the wire (the log never holds a float), but
/// a float that does arrive is kept as one.
public enum AuditValue: Equatable, Sendable {
  case null
  case bool(Bool)
  case int(Int)
  case double(Double)
  case string(String)
  case array([AuditValue])
  case object([String: AuditValue])

  /// The value of a decoded JSON fragment (`JSONSerialization`'s output, or a dictionary of
  /// strings, numbers and booleans, as `NanoAuditEntry.object` is).
  public init(json: Any) {
    switch json {
    case is NSNull:
      self = .null
    case let text as String:
      self = .string(text)
    case let number as NSNumber:
      if number.isAuditBoolean {
        self = .bool(number.boolValue)
      } else if ["d", "f"].contains(String(cString: number.objCType)) {
        self = .double(number.doubleValue)
      } else {
        self = .int(number.intValue)
      }
    case let items as [Any]:
      self = .array(items.map(AuditValue.init(json:)))
    case let fields as [String: Any]:
      self = .object(fields.mapValues(AuditValue.init(json:)))
    default:
      self = .null
    }
  }

  public var string: String? {
    if case .string(let text) = self { text } else { nil }
  }

  public var int: Int? {
    if case .int(let number) = self { number } else { nil }
  }

  public var bool: Bool? {
    if case .bool(let flag) = self { flag } else { nil }
  }

  /// The value's text for a list or a detail: a string as it is, a number or boolean
  /// written out, nothing for null, JSON for an array or object.
  public var text: String {
    switch self {
    case .null: ""
    case .bool(let flag): flag ? "true" : "false"
    case .int(let number): String(number)
    case .double(let number): String(number)
    case .string(let text): text
    case .array, .object: json
    }
  }

  /// The value as compact JSON text (keys sorted).
  public var json: String {
    let options: JSONSerialization.WritingOptions = [
      .sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed,
    ]
    guard let data = try? JSONSerialization.data(withJSONObject: foundation, options: options)
    else { return "" }
    return String(decoding: data, as: UTF8.self)
  }

  var foundation: Any {
    switch self {
    case .null: NSNull()
    case .bool(let flag): flag
    case .int(let number): number
    case .double(let number): number
    case .string(let text): text
    case .array(let items): items.map(\.foundation)
    case .object(let fields): fields.mapValues(\.foundation)
    }
  }
}

extension NSNumber {
  /// True for a JSON `true` or `false` rather than a number.
  fileprivate var isAuditBoolean: Bool {
    #if canImport(Darwin)
      return CFGetTypeID(self) == CFBooleanGetTypeID()
    #else
      return String(cString: objCType) == "c"
    #endif
  }
}

/// One entry of the audit log, as the harness served it: the fields every kind has, and the
/// kind's own in `fields` (everything else the entry carried, including fields a newer
/// harness adds, so none is lost). The entry's `prev` and `hash` are the chain's links.
public struct AuditEntry: Equatable, Sendable, Identifiable {
  /// The entry's version (`v`), 1 so far.
  public var version: Int
  /// The entry's place in the chain: counts up from 1 across all the log's files.
  public var seq: Int
  /// When it was written, local and offset-aware (`2026-11-22 21:14:03+08:00`), as sent.
  public var at: String
  /// `tool-call`, `approval`, `script-run`, `agent`, `mail` or `audit`; a kind this client
  /// doesn't know is kept as sent.
  public var kind: String
  /// The agent that acted (`arch/designer-3`), when the entry has one.
  public var agent: String?
  public var conversation: String?
  public var microspace: String?
  public var host: String?
  public var prev: String?
  public var hash: String?
  /// The kind's own fields, and any others the entry carried, by name.
  public var fields: [String: AuditValue]

  public var id: Int { seq }

  public init(
    version: Int = 1, seq: Int, at: String, kind: String, agent: String? = nil,
    conversation: String? = nil, microspace: String? = nil, host: String? = nil,
    prev: String? = nil, hash: String? = nil, fields: [String: AuditValue] = [:]
  ) {
    self.version = version
    self.seq = seq
    self.at = at
    self.kind = kind
    self.agent = agent
    self.conversation = conversation
    self.microspace = microspace
    self.host = host
    self.prev = prev
    self.hash = hash
    self.fields = fields
  }

  /// The entry in a decoded JSON object; nil without an integer `seq` and a string `kind`.
  /// `at` reads as empty when it is missing.
  init?(object: [String: Any]) {
    let f = AuditFields(object)
    guard let seq = f.int("seq"), let kind = f.string("kind") else { return nil }
    self.init(
      version: f.int("v") ?? 1, seq: seq, at: f.string("at") ?? "", kind: kind,
      agent: f.string("agent"), conversation: f.string("conversation"),
      microspace: f.string("microspace"), host: f.string("host"), prev: f.string("prev"),
      hash: f.string("hash"),
      fields: object.filter { !Self.commonKeys.contains($0.key) }.mapValues(AuditValue.init(json:)))
  }

  private static let commonKeys: Set<String> = [
    "v", "seq", "at", "kind", "agent", "conversation", "microspace", "host", "prev", "hash",
  ]

  /// When it was written, nil when `at` doesn't read as a date-time.
  public var date: Date? { HarnessDateTime.date(from: at) }

  // MARK: The kinds' own fields

  /// A `tool-call`'s tool name.
  public var tool: String? { fields["tool"]?.string }
  /// Joins a `tool-call` to its `approval` and to the `script-run` it started, and finds the
  /// call in its transcript.
  public var callID: String? { fields["call_id"]?.string }
  /// A `tool-call`'s arguments, capped by the writer (an object, or text), when it kept any.
  public var args: AuditValue? { fields["args"] }
  /// False when the call ran outside the sandbox; nil on a kind without it.
  public var sandboxed: Bool? { fields["sandboxed"]?.bool }
  /// A `tool-call`'s outcome: `ok`, `error`, `declined` or `interrupted`.
  public var outcome: String? { fields["outcome"]?.string }
  public var durationMs: Int? { fields["duration_ms"]?.int }
  /// A shell call's exit code (only `run-shell*` calls have one).
  public var exitCode: Int? { fields["exit_code"]?.int }
  /// What a call was for (`commit`, `push`, `release`, `install`, `agent-start`…), when the
  /// writer could tell.
  public var category: String? { fields["category"]?.string }
  /// True when the writer trimmed the arguments to fit the entry's size cap.
  public var truncated: Bool { fields["truncated"]?.bool ?? false }
  /// An `approval`'s subject, a `mail`'s subject.
  public var subject: String? { fields["subject"]?.string }
  /// An `approval`'s answer.
  public var answer: String? { fields["answer"]?.string }
  /// The choice id an `approval` at a gate with choices was answered with (`yes`, `no`,
  /// `cancel`, `send`...); never the text after it. Nil from an older writer or at a gate
  /// without choices.
  public var choice: String? { fields["choice"]?.string }
  /// How an `approval` was answered: `mac-transcript`, `phone`, `notification`, `watch`,
  /// `terminal` or `pass`.
  public var via: String? { fields["via"]?.string }
  /// A `mail` entry's urgent mark.
  public var isUrgent: Bool { fields["urgent"]?.bool ?? false }
}

/// A decoded object's typed reads (a boolean is not a number, an integer is not a string).
struct AuditFields {
  let object: [String: Any]
  init(_ object: [String: Any]) { self.object = object }

  func string(_ key: String) -> String? { object[key] as? String }

  func bool(_ key: String) -> Bool? {
    guard let number = object[key] as? NSNumber, number.isAuditBoolean else { return nil }
    return number.boolValue
  }

  func int(_ key: String) -> Int? {
    // The wire's numbers are integers: a float is not one (3.7 is not seq 3).
    guard let number = object[key] as? NSNumber, !number.isAuditBoolean,
      !(["d", "f"].contains(String(cString: number.objCType)))
    else { return nil }
    return number.intValue
  }

  func dict(_ key: String) -> [String: Any]? { object[key] as? [String: Any] }

  func objects(_ key: String) -> [[String: Any]]? {
    (object[key] as? [Any]).map { $0.compactMap { $0 as? [String: Any] } }
  }
}


// MARK: The chain

/// The state of the log's hash chain, which every answer carries (`chain`).
public struct AuditChain: Equatable, Sendable {
  /// A seq, the hash of its entry and the entry's `at` (as the entry writes it, with an
  /// offset; empty when the harness sent none).
  public struct Point: Equatable, Sendable {
    public var seq: Int
    public var hash: String
    public var at: String

    public init(seq: Int, hash: String, at: String = "") {
      self.seq = seq
      self.hash = hash
      self.at = at
    }
  }

  /// The oldest entry still held (retention deletes whole days from the old end): its seq,
  /// the hash of the entry before it (`prev`; empty when nothing was ever trimmed), and the
  /// day the last trim deleted (`day`, `2026-08-01`; empty when nothing was). The day is
  /// whatever the `trimmed` entry says, so a forger writes it too: a hint for a display
  /// ("history starts after …"), never a check.
  public struct FirstKept: Equatable, Sendable {
    public var seq: Int
    public var prev: String
    public var day: String

    public init(seq: Int, prev: String, day: String = "") {
      self.seq = seq
      self.prev = prev
      self.day = day
    }
  }

  /// A place the harness's own check found the chain wrong.
  public struct Break: Equatable, Sendable {
    /// `mismatch` (a hash that isn't what its entry hashes to), `gap` (a seq missing) or
    /// `torn` (a partial last line: noted, not a fault); a kind this client doesn't know (the
    /// harness's own `Unknown`, or one a newer harness adds) is kept as sent, and counts as an
    /// alteration, so a new kind never fails a frame and never goes unnoticed.
    public var seq: Int
    public var kind: String

    public static let mismatch = "mismatch"
    public static let gap = "gap"
    public static let torn = "torn"
    /// The kind the alarm names when the chain is not `ok` and no break says why.
    public static let unreported = "unreported"

    public init(seq: Int, kind: String) {
      self.seq = seq
      self.kind = kind
    }

    /// Whether the break says the log was altered (`torn` doesn't: a crash leaves one).
    public var isAlteration: Bool { kind != Self.torn }
  }

  /// The harness's own verdict on the chain; false when it found a break.
  public var ok: Bool
  /// The newest entry; nil for a log with no entries.
  public var head: Point?
  public var firstKept: FirstKept?
  public var breaks: [Break]
  /// The highest seq any client marked seen (`seen`, the trail's "new since you last
  /// looked" mark, shared by the Mac and the phone); 0 when nothing is marked, and for a
  /// harness that doesn't send it.
  public var seen: Int
  /// How many notable entries (`AuditEntry.isNotable`) are above `seen`: the badge. 0 when
  /// there are none, and for a harness that doesn't send it.
  public var unseen: Int
  /// The last `client_seq` this harness has written for the watcher's `client_id` (the phone's
  /// nanoagent entries; fx-microprotocol 6.1.0), 0 when none; nil when the frame had no
  /// `nano_seq`: the harness predates it, or the attach named no `client_id`. Its presence
  /// says the harness takes `audit-nano`, and its value says where the phone resumes.
  public var nanoSeq: Int?

  /// Whether the harness takes `audit-nano` from this watcher: the frame carried `nano_seq`.
  public var carriesNano: Bool { nanoSeq != nil }

  public init(
    ok: Bool = true, head: Point? = nil, firstKept: FirstKept? = nil, breaks: [Break] = [],
    seen: Int? = nil, unseen: Int = 0, nanoSeq: Int? = nil
  ) {
    self.nanoSeq = nanoSeq
    self.ok = ok
    self.head = head
    self.firstKept = firstKept
    self.breaks = breaks
    self.seen = seen ?? 0
    self.unseen = unseen
  }

  /// The chain in a decoded JSON object; nil without a boolean `ok`. A `head`, `first_kept`
  /// or break of the wrong shape reads as absent.
  init?(object: [String: Any]) {
    let f = AuditFields(object)
    guard let ok = f.bool("ok") else { return nil }
    var head: Point?
    if let h = f.dict("head").map(AuditFields.init), let seq = h.int("seq"),
      let hash = h.string("hash")
    {
      head = Point(seq: seq, hash: hash, at: h.string("at") ?? "")
    }
    var firstKept: FirstKept?
    if let k = f.dict("first_kept").map(AuditFields.init), let seq = k.int("seq") {
      firstKept = FirstKept(seq: seq, prev: k.string("prev") ?? "", day: k.string("day") ?? "")
    }
    let breaks = (f.objects("breaks") ?? []).compactMap { entry -> Break? in
      let b = AuditFields(entry)
      guard let seq = b.int("seq"), let kind = b.string("kind") else { return nil }
      return Break(seq: seq, kind: kind)
    }
    self.init(
      ok: ok, head: head, firstKept: firstKept, breaks: breaks, seen: f.int("seen"),
      unseen: f.int("unseen") ?? 0, nanoSeq: f.int("nano_seq"))
  }
}

/// The hash of one entry, as `audit-hashes` answers an `audit-verify`: nil when the log has
/// no entry at that seq (trimmed, or deleted).
public struct AuditHash: Equatable, Sendable {
  public var seq: Int
  public var hash: String?

  public init(seq: Int, hash: String?) {
    self.seq = seq
    self.hash = hash
  }
}


// MARK: Frames

/// One line of an audit session's traffic, to its watchers (an `event`'s payload). Every
/// frame carries the chain.
public enum HarnessAuditEvent: Equatable, Sendable {
  /// `{"type":"audit","chain":{…}}`: sent on attach, to that watcher alone, with no entries.
  case snapshot(chain: AuditChain)
  /// `audit-page`: an answer to `audit-query`, newest first; `next` is the `before` to ask
  /// for the following (older) page with, nil on the last.
  case page(entries: [AuditEntry], next: Int?, chain: AuditChain)
  /// `audit-appended`: the entries that matched the follow's filter, as they were written.
  case appended(entries: [AuditEntry], chain: AuditChain)
  /// `audit-hashes`: an answer to `audit-verify`, in the order asked.
  case hashes([AuditHash], chain: AuditChain)
  /// `audit-seen`: a client moved the seen mark; every watcher gets the new chain, with its
  /// `seen` and `unseen`.
  case seen(chain: AuditChain)
  /// `audit-nano` (fx-microprotocol 6.1.0): the answer to a phone's `audit-nano`, to the sender
  /// alone; its chain's `nano_seq` is the new cursor, the highest `client_seq` written for the
  /// watcher's `client_id` (a frame whose entries were all written already is answered the
  /// same). The phone drops what is at or below it from its queue.
  case nano(chain: AuditChain)
  /// `audit-error` (fx-microprotocol 5.16.0): the harness refused the latest `audit-query`,
  /// `audit-follow` or `audit-verify` (or, with a harness that has the seen mark, an
  /// `audit-notified` or `audit-seen`). It carries no chain, and ends the wait for that
  /// request: show `detail` as it is (it may be empty) and do not retry on your own.
  case refused(kind: AuditRefusedKind, detail: String)
  /// A type this client doesn't know, or a known one without its fields: skipped.
  case unknown(type: String)

  /// The event in `payload` (an `event`'s payload, as JSON text); nil when it isn't a JSON
  /// object with a string `type`. An entry that doesn't decode is skipped, not the frame.
  public init?(payload: String) {
    guard let object = HarnessJSON.object(payload), let type = object["type"] as? String else {
      return nil
    }
    let f = AuditFields(object)
    if type == "audit-error" {
      guard let kind = f.string("kind") else { self = .unknown(type: type); return }
      self = .refused(kind: AuditRefusedKind(wire: kind), detail: f.string("detail") ?? "")
      return
    }
    guard let chain = f.dict("chain").flatMap(AuditChain.init(object:)) else {
      self = .unknown(type: type)
      return
    }
    let entries = (f.objects("entries") ?? []).compactMap(AuditEntry.init(object:))
    switch type {
    case "audit":
      self = .snapshot(chain: chain)
    case "audit-page":
      guard f.objects("entries") != nil else { self = .unknown(type: type); return }
      self = .page(entries: entries, next: f.int("next"), chain: chain)
    case "audit-appended":
      // With no `entries`, or none: the harness's bare frame, sent when a notable entry
      // lands that the watcher's filter doesn't match, so `chain.unseen` stays true.
      self = .appended(entries: entries, chain: chain)
    case "audit-seen":
      self = .seen(chain: chain)
    case "audit-nano":
      self = .nano(chain: chain)
    case "audit-hashes":
      guard let rows = f.objects("hashes") else { self = .unknown(type: type); return }
      let hashes = rows.compactMap { row -> AuditHash? in
        let r = AuditFields(row)
        guard let seq = r.int("seq") else { return nil }
        return AuditHash(seq: seq, hash: r.string("hash"))
      }
      self = .hashes(hashes, chain: chain)
    default:
      self = .unknown(type: type)
    }
  }

  /// The chain the frame carried; nil for an unknown frame.
  public var chain: AuditChain? {
    switch self {
    case .snapshot(let chain), .page(_, _, let chain), .appended(_, let chain),
      .hashes(_, let chain), .seen(let chain), .nano(let chain):
      chain
    case .refused, .unknown:
      nil
    }
  }
}

/// The request an `audit-error` refused.
public enum AuditRefusedKind: Equatable, Sendable {
  case query
  case follow
  case verify
  /// An `audit-notified` the harness couldn't resolve, or refused over its rate cap. A report
  /// is fire and forget: log it, never show it as the trail's own refusal.
  case notified
  /// An `audit-seen` the harness refused.
  case seen
  /// An `audit-nano` the harness refused whole (a malformed entry, or over its rate cap):
  /// nothing was written, so the same entries can go again, after a minute.
  case nano
  /// A kind a newer harness adds, kept as sent: it ends no wait this client knows of.
  case other(String)

  init(wire: String) {
    switch wire {
    case "query": self = .query
    case "follow": self = .follow
    case "verify": self = .verify
    case "notified": self = .notified
    case "seen": self = .seen
    case "nano": self = .nano
    default: self = .other(wire)
    }
  }
}

/// A refusal the session shows: which request, and the harness's own words.
public struct AuditRefusal: Equatable, Sendable {
  public var kind: AuditRefusedKind
  /// The harness's text, as it came (it may be empty).
  public var detail: String

  public init(kind: AuditRefusedKind, detail: String) {
    self.kind = kind
    self.detail = detail
  }
}

/// What a query or a follow keeps: all optional and ANDed, as the harness reads them. An
/// empty list or a nil is "any".
public struct AuditFilter: Equatable, Sendable {
  public var agents: [String]
  public var microspaces: [String]
  public var kinds: [String]
  public var categories: [String]
  public var outcomes: [String]
  public var sandboxed: Bool?
  /// A date-time with an offset, as an entry's `at` is written (`2026-11-22 00:00:00+08:00`).
  public var since: String?
  public var until: String?
  /// Free text, matched in the entry's fields.
  public var text: String?
  /// Keep only the notable entries (`AuditEntry.isNotable`), the set the badge's `unseen`
  /// counts, ANDed with the rest; sent only when true.
  public var notable: Bool
  /// Leave out the routine entries (`AuditEntry.isRoutine`), ANDed with the rest: the Actions
  /// preset, the default view (fx-microprotocol 6.9.0). Sent only when true.
  public var hideRoutine: Bool

  public init(
    agents: [String] = [], microspaces: [String] = [], kinds: [String] = [],
    categories: [String] = [], outcomes: [String] = [], sandboxed: Bool? = nil,
    since: String? = nil, until: String? = nil, text: String? = nil, notable: Bool = false,
    hideRoutine: Bool = false
  ) {
    self.notable = notable
    self.hideRoutine = hideRoutine
    self.agents = agents
    self.microspaces = microspaces
    self.kinds = kinds
    self.categories = categories
    self.outcomes = outcomes
    self.sandboxed = sandboxed
    self.since = since
    self.until = until
    self.text = text
  }

  /// Whether the filter keeps everything.
  public var isEmpty: Bool { self == AuditFilter() }

  /// The filter as the wire's object: only what is set (blank text counts as unset).
  var object: [String: Any] {
    var object: [String: Any] = [:]
    if !agents.isEmpty { object["agents"] = agents }
    if !microspaces.isEmpty { object["microspaces"] = microspaces }
    if !kinds.isEmpty { object["kinds"] = kinds }
    if !categories.isEmpty { object["categories"] = categories }
    if !outcomes.isEmpty { object["outcomes"] = outcomes }
    if let sandboxed { object["sandboxed"] = sandboxed }
    if let since { object["since"] = since }
    if let until { object["until"] = until }
    if let text, !text.trimmingCharacters(in: .whitespaces).isEmpty { object["text"] = text }
    if notable { object["notable"] = true }
    if hideRoutine { object["hide_routine"] = true }
    return object
  }
}

/// One input to an audit session, from a watcher (an `input`'s payload). The session takes
/// no write to the log.
public enum HarnessAuditInput: Equatable, Sendable {
  /// The newest `limit` entries matching `filter`, older than `before` when it is given.
  /// Answered by one `audit-page`.
  case query(filter: AuditFilter, before: Int? = nil, limit: Int = 200)
  /// Sends every later entry matching `filter` as it is written. One live filter per
  /// watcher: a new follow replaces the last.
  case follow(filter: AuditFilter)
  /// Asks for the hashes at these seqs. Answered by one `audit-hashes`, in this order.
  case verify(seqs: [Int])
  /// Tells the harness a client showed a notification, for the trail (maha writes the
  /// `notification` `shown` entry). Answered by nothing; by an `audit-error` of kind
  /// `notified` when it can't be resolved or is over the rate cap. Send it only to a harness
  /// whose `chain` carries `seen` (`AuditSession.report` checks).
  case notified(AuditNotified)
  /// Moves the shared seen mark up to `seq` (the newest shown); it never lowers it. Answered
  /// to every watcher by an `audit-seen` frame. Same harness condition as `notified`.
  case seen(seq: Int)
  /// Reports what the phone's nanoagents did (fx-microprotocol 6.1.0): the install's
  /// `client_id` and up to 50 entries, in `client_seq` order, each an object of the entry's
  /// own fields (`event`, `client_seq`, `client_at`, `nano`, `answer`, and the event's), as
  /// `NanoAuditEntry.object` writes it. The harness writes each once and answers with an
  /// `audit-nano` frame, or refuses the whole frame with an `audit-error` of kind `nano`.
  /// Send it only to a harness whose `chain` carries `nano_seq` (`AuditSession.reportNano`
  /// checks).
  case nano(clientID: String, entries: [AuditValue])

  /// The payload as JSON text, for `HarnessRequest.input`.
  public var payload: String {
    switch self {
    case .query(let filter, let before, let limit):
      var object: [String: Any] = ["type": "audit-query", "filter": filter.object, "limit": limit]
      if let before { object["before"] = before }
      return HarnessJSON.line(object)
    case .follow(let filter):
      return HarnessJSON.line(["type": "audit-follow", "filter": filter.object])
    case .verify(let seqs):
      return HarnessJSON.line(["type": "audit-verify", "seqs": seqs])
    case .notified(let notified):
      return HarnessJSON.line(notified.object)
    case .seen(let seq):
      return HarnessJSON.line(["type": "audit-seen", "seq": seq])
    case .nano(let clientID, let entries):
      return HarnessJSON.line(
        ["type": "audit-nano", "client_id": clientID, "entries": entries.map(\.foundation)])
    }
  }
}

/// A notification a client showed, as the `audit-notified` input reports it. The harness
/// resolves the agent, conversation and microspace itself, checks what it is told (a live
/// session, an ask that is the session's open or last one, a microspace with mail waiting),
/// caps `title` and `body`, and limits each client to 30 reports a minute.
public struct AuditNotified: Equatable, Sendable {
  /// What the notification is tied to: a live session (for an ask, a held message, or a
  /// "couldn't answer" note), or a microspace (for mail waiting).
  public enum Target: Equatable, Sendable {
    case session(HarnessSessionID)
    case location(String)
    /// An alert entry of the chain, by its `seq` (`what` `alert`; `AuditEntry.isAlert`).
    case alert(seq: Int)
  }

  /// What was shown.
  public enum What: String, Equatable, Sendable {
    /// An approval or a question.
    case ask
    /// Macromail holding a message.
    case held
    /// Mail waiting in a microspace (a `location`, not a session).
    case mail
    /// The note that an answer couldn't be sent (an ask that was not answered).
    case notAnswered = "not-answered"
    /// The banner a front end posted for an alert (`AuditEntry.isAlert`; fx-microprotocol
    /// 6.9.0). Send it only to a harness whose `chain` has `alerts` (`AuditSession.report`
    /// checks), tied to the entry with `Target.alert`.
    case alert
  }

  public var target: Target
  public var what: What
  /// The ask the notification was about (an approval's or question's id; `held` for Macromail's).
  public var ask: String?
  public var title: String
  public var body: String
  /// When the client showed it, with an offset (`2026-11-23 22:04:10+11:00`); the entry's own
  /// `at` stays the moment the harness wrote it.
  public var shownAt: String?

  public init(
    target: Target, what: What, ask: String? = nil, title: String, body: String = "",
    shownAt: String? = nil
  ) {
    self.target = target
    self.what = what
    self.ask = ask
    self.title = title
    self.body = body
    self.shownAt = shownAt
  }

  var object: [String: Any] {
    var object: [String: Any] = [
      "type": "audit-notified", "what": what.rawValue, "title": title, "body": body,
    ]
    switch target {
    case .session(let session): object["session"] = session
    case .location(let location): object["location"] = location
    case .alert(let seq): object["seq"] = seq
    }
    if let ask { object["ask"] = ask }
    if let shownAt { object["shown_at"] = shownAt }
    return object
  }
}


// MARK: The anchor

/// Why a front end should say the audit log was altered (a red "Audit log altered" banner,
/// naming the seq).
public enum AuditAlarm: Codable, Equatable, Sendable {
  /// The harness returned a different hash for a seq the anchor holds.
  case hashChanged(seq: Int)
  /// The harness has no entry at a seq the anchor holds, though the log should still keep
  /// it: the seq is at or after the first kept, or its `at` is too recent for a trim to have
  /// taken it (`AuditAnchor.mustBeKept`), whatever the first kept says: it was deleted.
  case entryMissing(seq: Int)
  /// The log's head is older than one the anchor has seen: the log was deleted and started
  /// over. `head` is 0 for a log with no entries.
  case logRestarted(seen: Int, head: Int)
  /// The first kept seq went backwards.
  case firstKeptBackwards(was: Int, now: Int)
  /// The first kept entry's `prev` isn't the hash the anchor holds for the entry before it.
  case firstKeptMismatch(seq: Int)
  /// The harness's own check found the chain broken (`mismatch` or `gap`; a torn last line
  /// is not an alteration and raises nothing).
  case chainBroken(seq: Int, kind: String)
  /// The first kept seq is more than one past the head: no trim does that (it keeps the
  /// newest entry at least), so the log's end was cut off.
  case firstKeptPastHead(kept: Int, head: Int)

  /// The seq to name in the banner.
  public var seq: Int {
    switch self {
    case .hashChanged(let seq), .entryMissing(let seq), .firstKeptMismatch(let seq),
      .chainBroken(let seq, _):
      seq
    case .logRestarted(_, let head): head
    case .firstKeptBackwards(_, let now): now
    case .firstKeptPastHead(let kept, _): kept
    }
  }

  /// A line for the banner.
  public var message: String {
    switch self {
    case .hashChanged(let seq): "Entry \(seq) no longer has the hash this device saw."
    case .entryMissing(let seq): "Entry \(seq) is gone, though it should have been kept."
    case .logRestarted(let seen, let head):
      "The log ends at \(head), but this device has seen \(seen): it was deleted and started over."
    case .firstKeptBackwards(let was, let now):
      "The oldest kept entry went back from \(was) to \(now)."
    case .firstKeptMismatch(let seq):
      "The chain before entry \(seq) isn't what this device saw."
    case .chainBroken(let seq, let kind): "The chain is broken at \(seq) (\(kind))."
    case .firstKeptPastHead(let kept, let head):
      "The oldest kept entry is \(kept), past the log's end at \(head): the log was cut off."
    }
  }
}

/// What a front end remembers of the log, to notice an alteration of the copy it reads: one
/// head (seq, hash and `at`) per day, the highest head seq it has seen, and the first kept seq.
/// FXIsoscope's copy is the one that counts, since FXMacroscope's sits on the same disk as
/// the log; both run the same checks.
///
/// A front end `check`s each answer against the anchor first, and `observe`s it only when
/// nothing was raised (`accept` does both), so an altered log never becomes the new truth.
/// The alarms raised are kept in the anchor, so they survive a relaunch, and while there are
/// any the anchor takes in nothing (`observe` does nothing) until `rebase`: the evidence
/// stays as it was.
public struct AuditAnchor: Codable, Equatable, Sendable {
  /// A day's newest head the anchor has seen: the entry's seq, hash and `at` (a trim is
  /// judged by the `at` the anchor stored before any tampering, never by what a
  /// `trimmed` entry says).
  public struct Head: Codable, Equatable, Sendable {
    public var seq: Int
    public var hash: String
    public var at: String

    public init(seq: Int, hash: String, at: String = "") {
      self.seq = seq
      self.hash = hash
      self.at = at
    }

    private enum CodingKeys: String, CodingKey { case seq, hash, at }

    // `at` defaults to empty, so an anchor saved before heads carried it still loads (its
    // heads then count as recent: never taken for trimmed).
    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      seq = try c.decode(Int.self, forKey: .seq)
      hash = try c.decode(String.self, forKey: .hash)
      at = try c.decodeIfPresent(String.self, forKey: .at) ?? ""
    }
  }

  /// How long the harness keeps the log's files (it deletes whole days older than this).
  public static let retentionDays = 90
  /// The days of slack for the day a file is named for and the hour a trim runs.
  public static let marginDays = 2

  /// The newest head seen on each day, by UTC day (`2026-11-22`, as the log's files are named).
  public private(set) var heads: [String: Head]
  /// The highest head seq seen.
  public private(set) var highestSeq: Int
  /// The highest first-kept seq seen; nil before any.
  public private(set) var firstKeptSeq: Int?
  /// What was raised and not yet acknowledged, oldest first, each once.
  public private(set) var alarms: [AuditAlarm]

  public init(
    heads: [String: Head] = [:], highestSeq: Int = 0, firstKeptSeq: Int? = nil,
    alarms: [AuditAlarm] = []
  ) {
    self.heads = heads
    self.highestSeq = highestSeq
    self.firstKeptSeq = firstKeptSeq
    self.alarms = alarms
  }

  // Read with defaults, so a file saved by an older or newer build is not taken for damaged.
  private enum CodingKeys: String, CodingKey {
    case heads, highestSeq, firstKeptSeq, alarms
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    heads = try c.decodeIfPresent([String: Head].self, forKey: .heads) ?? [:]
    highestSeq = try c.decodeIfPresent(Int.self, forKey: .highestSeq) ?? 0
    firstKeptSeq = try c.decodeIfPresent(Int.self, forKey: .firstKeptSeq)
    // An alarm list that doesn't decode throws (the store calls the file damaged): dropping
    // it would unfreeze the anchor and lose the evidence. A missing list is no alarms.
    alarms = try c.decodeIfPresent([AuditAlarm].self, forKey: .alarms) ?? []
  }

  /// Whether the anchor holds nothing yet.
  public var isEmpty: Bool { heads.isEmpty && highestSeq == 0 && alarms.isEmpty }

  /// The seqs to send in `audit-verify` on a reconnect: each day's head, in order.
  public var seqsToVerify: [Int] { Array(Set(heads.values.map(\.seq))).sorted() }

  /// The hash the anchor holds for `seq`, when it holds one.
  public func hash(at seq: Int) -> String? {
    heads.values.first { $0.seq == seq }?.hash
  }

  /// The head the anchor holds at `seq`, when it holds one.
  public func head(at seq: Int) -> Head? {
    heads.values.first { $0.seq == seq }
  }

  /// Whether a trim cannot legitimately have taken `head` yet: its `at` is newer than
  /// `now` less the retention plus the margin. A head whose `at` is empty (an older harness
  /// sent none, or the anchor was saved before heads kept it) is dated by `day`, the UTC day
  /// the anchor itself filed it under, taken at the end of that day: the anchor's own record,
  /// never the harness's. A head with neither, or an `at` that doesn't parse, counts as
  /// recent, since nothing says it is old.
  ///
  /// The rule counts from this device's clock: a clock set months back makes old heads look
  /// recent (a false alarm), and one set ahead hides a deletion.
  public func mustBeKept(_ head: Head, day: String? = nil, now: Date) -> Bool {
    var parsed = HarnessDateTime.date(from: head.at)
    if head.at.isEmpty, let day { parsed = HarnessDateTime.date(from: day + " 23:59:59+00:00") }
    guard let at = parsed else { return true }
    let days = Self.retentionDays - Self.marginDays
    return at > now.addingTimeInterval(-Double(days) * 86_400)
  }

  /// What `chain` alone raises, against what the anchor holds (`now` is the time the
  /// retention is counted back from).
  public func check(chain: AuditChain, now: Date = Date()) -> [AuditAlarm] {
    var alarms: [AuditAlarm] = []
    for found in chain.breaks where found.isAlteration {
      alarms.append(.chainBroken(seq: found.seq, kind: found.kind))
    }
    // The harness's own verdict is not ok, though no break names an alteration: a content
    // edit that keeps every hash and `prev` shows only there (`audit-hashes` returns the
    // stored hashes), so it is raised, naming the breaks' seqs, or the head when none.
    if !chain.ok && !chain.breaks.contains(where: \.isAlteration) {
      if chain.breaks.isEmpty {
        alarms.append(.chainBroken(seq: chain.head?.seq ?? 0, kind: AuditChain.Break.unreported))
      } else {
        for found in chain.breaks { alarms.append(.chainBroken(seq: found.seq, kind: found.kind)) }
      }
    }
    let head = chain.head?.seq ?? 0
    if let kept = chain.firstKept, kept.seq > head + 1 {
      alarms.append(.firstKeptPastHead(kept: kept.seq, head: head))
    }
    if head < highestSeq { alarms.append(.logRestarted(seen: highestSeq, head: head)) }
    if let kept = chain.firstKept {
      if let was = firstKeptSeq, kept.seq < was {
        alarms.append(.firstKeptBackwards(was: was, now: kept.seq))
      }
      if kept.seq > 1, let stored = hash(at: kept.seq - 1), stored != kept.prev {
        alarms.append(.firstKeptMismatch(seq: kept.seq))
      }
      // A head too recent to have been trimmed that lies before the first kept: the log was
      // cut, with a forged `trimmed` entry to say it was a trim.
      for (day, stored) in heads.sorted(by: { $0.value.seq < $1.value.seq })
      where stored.seq < kept.seq && mustBeKept(stored, day: day, now: now) {
        alarms.append(.entryMissing(seq: stored.seq))
      }
    }
    return alarms
  }

  /// What an `audit-hashes` answer and its chain raise: `check(chain:)`, and for each seq
  /// the anchor holds that was asked (`asked`, by default every seq it holds), a hash that
  /// changed, or none where the log should still keep one: a seq at or after the first kept,
  /// or one too recent to have been trimmed (`mustBeKept`); an older seq before the first
  /// kept was trimmed, which is fine. A seq the answer leaves out counts as none, so an
  /// answer that is short, or empty, raises what a `null` would.
  public func check(
    hashes: [AuditHash], chain: AuditChain, asked: [Int]? = nil, now: Date = Date()
  ) -> [AuditAlarm] {
    var alarms = check(chain: chain, now: now)
    let firstKept = chain.firstKept?.seq ?? 1
    var answered: [Int: String?] = [:]
    for answer in hashes where answered[answer.seq] == nil { answered[answer.seq] = .some(answer.hash) }
    for seq in Set(asked ?? seqsToVerify).sorted() {
      guard let stored = hash(at: seq) else { continue }
      if let returned = answered[seq] ?? nil {
        if returned != stored { alarms.append(.hashChanged(seq: seq)) }
      } else if seq >= firstKept
        || heads.first(where: { $0.value.seq == seq })
          .map({ mustBeKept($0.value, day: $0.key, now: now) }) ?? false
      {
        if !alarms.contains(.entryMissing(seq: seq)) { alarms.append(.entryMissing(seq: seq)) }
      }
    }
    return alarms
  }

  /// Keeps these alarms, each once, after the ones held.
  public mutating func raise(_ raised: [AuditAlarm]) {
    for alarm in raised where !alarms.contains(alarm) { alarms.append(alarm) }
  }

  /// Drops the held alarms when every one is a `logRestarted` whose seen mark the live
  /// `head` has reached; returns them (empty, and nothing dropped, when any other kind is
  /// held, or any restart alarm is still ahead of the head). The caller must have checked
  /// the stored hashes against a live answer first (132923): a log that started over has
  /// other hashes at those seqs.
  public mutating func clearRestartAlarms(liveHead head: Int) -> [AuditAlarm] {
    guard !alarms.isEmpty else { return [] }
    for alarm in alarms {
      // The hash at the seen mark must be one the live answer was checked against.
      guard case .logRestarted(let seen, _) = alarm, head >= seen, hash(at: seen) != nil
      else { return [] }
    }
    let cleared = alarms
    alarms = []
    return cleared
  }

  /// Takes `chain` as seen on `day` (a UTC day, `2026-11-22`): its head is the day's head
  /// when it is not older than the one held, the highest seqs only go up, and the heads
  /// before the first kept entry (trimmed) are dropped. Call it for a chain that raised
  /// nothing; it does nothing while the anchor holds alarms.
  public mutating func observe(_ chain: AuditChain, day: String) {
    guard alarms.isEmpty else { return }
    if let head = chain.head {
      if (heads[day]?.seq ?? 0) <= head.seq {
        heads[day] = Head(seq: head.seq, hash: head.hash, at: head.at)
      }
      highestSeq = max(highestSeq, head.seq)
    }
    if let kept = chain.firstKept {
      firstKeptSeq = max(firstKeptSeq ?? 0, kept.seq)
      heads = heads.filter { $0.value.seq >= kept.seq }
    }
  }

  /// `check(chain:)`, then `observe` when it raised nothing, else keep the alarms; them.
  @discardableResult
  public mutating func accept(
    chain: AuditChain, day: String, now: Date = Date()
  ) -> [AuditAlarm] {
    let raised = check(chain: chain, now: now)
    if raised.isEmpty { observe(chain, day: day) } else { raise(raised) }
    return raised
  }

  /// `check(hashes:chain:asked:)`, then `observe` when it raised nothing, else keep the
  /// alarms; them.
  @discardableResult
  public mutating func accept(
    hashes: [AuditHash], chain: AuditChain, day: String, asked: [Int]? = nil,
    now: Date = Date()
  ) -> [AuditAlarm] {
    let raised = check(hashes: hashes, chain: chain, asked: asked, now: now)
    if raised.isEmpty { observe(chain, day: day) } else { raise(raised) }
    return raised
  }

  /// Forgets everything the anchor holds (every day's head, not only the one that raised an
  /// alarm, and the alarms) and starts from `chain`: what the human chooses after an alarm
  /// they have looked into, so it stops raising.
  public mutating func rebase(to chain: AuditChain, day: String) {
    self = AuditAnchor()
    observe(chain, day: day)
  }
}

/// Where an anchor lives between runs: a JSON file.
public struct AuditAnchorStore: Sendable {
  public var url: URL

  public init(url: URL) { self.url = url }

  /// The saved anchor; an empty one when there is no file. A file that doesn't decode
  /// throws, so a damaged anchor is not taken for a fresh one.
  public func load() throws -> AuditAnchor {
    guard FileManager.default.fileExists(atPath: url.path) else { return AuditAnchor() }
    return try JSONDecoder().decode(AuditAnchor.self, from: Data(contentsOf: url))
  }

  /// Writes the anchor (the whole file, in one step).
  public func save(_ anchor: AuditAnchor) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    try encoder.encode(anchor).write(to: url, options: .atomic)
  }
}


// MARK: The client

#if canImport(Observation)
  import Observation

  /// The audit log a front end shows from an `audit` session (`HarnessAuditEvent`): the
  /// chain, the entries held (newest first), the cursor to older ones, and the anchor's
  /// alarms.
  ///
  /// The session holds what the harness last said. `show` sends the filter as a follow (the
  /// live end) and a query (the newest page); `loadMore` asks for the next older page;
  /// answers to a filter the front end has since changed are dropped. An entry that arrives
  /// twice (a follow beside a page) is kept once. On the first snapshot of a connection it
  /// asks for the hashes at the anchor's seqs, and the answer, with every chain, runs the
  /// anchor's rules: `alarms` is what they raised.
  @MainActor
  @Observable
  public final class AuditSession {
    /// The latest chain any frame carried; nil before the first.
    public private(set) var chain: AuditChain?
    /// The entries held, newest first, for the filter shown.
    public private(set) var entries: [AuditEntry] = []
    /// The `before` to ask for the next older page with; nil when the last page came (or
    /// none has).
    public private(set) var next: Int?
    /// The harness's latest refusal of a request (`audit-error`): show its `detail` as it
    /// is; nothing is retried. Cleared by the next request sent, and by `reset()`.
    public private(set) var refusal: AuditRefusal?
    /// The filter the live end follows: the shown one, unless the harness refused the follow
    /// (`refusal` says so), when it is the follow before, which still runs. Entries that
    /// arrive from the follow are kept only while it is the filter shown.
    public private(set) var followFilter = AuditFilter()
    /// The filter shown.
    public private(set) var filter = AuditFilter()
    /// The harness's latest refusal of a report or a seen mark (`audit-error` of kind
    /// `notified` or `seen`): fire and forget, so it is kept apart from `refusal` and the
    /// trail shows nothing of it; log it. Cleared by `reset()`.
    public private(set) var reportRefusal: AuditRefusal?
    /// How many `audit-nano` answers have arrived, since this session began: each says the
    /// harness has written (or already had) a frame, and its chain's `nanoSeq` is the new
    /// cursor. Watch it with `nanoSeq` to acknowledge the phone's queue and send the next
    /// frame; the cursor may not move on an answer to a frame resent.
    public private(set) var nanoAnswers = 0
    /// How many `audit-nano` frames the harness has refused whole since this session began;
    /// the refusal itself is in `reportRefusal`.
    public private(set) var nanoRefusals = 0
    /// Whether a snapshot has arrived yet.
    public private(set) var hasSnapshot = false
    /// Whether a page asked for is still to come.
    public private(set) var isLoading = false
    /// What the anchor holds, alarms included; saved through `anchorChanged` whenever it
    /// changes, so an alarm is still there after a relaunch.
    public private(set) var anchor: AuditAnchor
    /// What the anchor's rules raised, until `acknowledgeAlarms`. While there are any the
    /// anchor takes in nothing, and `reset()` leaves them.
    public var alarms: [AuditAlarm] { anchor.alarms }

    /// How many entries a page asks for.
    public let pageSize: Int

    @ObservationIgnored private var send: (@MainActor (String) -> Void)?
    /// The filter's generation, bumped by each `show`; a page of an older one is dropped.
    @ObservationIgnored private var generation = 0
    /// The generations of the queries sent and not yet answered, oldest first (the harness
    /// answers in order).
    @ObservationIgnored private var pending: [Int] = []
    @ObservationIgnored private var verifiedThisConnection = false
    /// True from asking for hashes until they arrive: no chain is taken into the anchor in
    /// between, or the head it holds would be replaced before the answer is checked.
    @ObservationIgnored private var awaitingVerify = false
    /// The harness refused this connection's `audit-verify` and none has been answered since:
    /// the held hashes were never compared, so the anchor takes nothing in (a head held from
    /// earlier today would be overwritten before it was checked), though every chain still
    /// goes through `check(chain:)` and raises. Cleared by `connect` (the next connection
    /// verifies again), by an answered verify that covered the anchor, and by `reset()`.
    public private(set) var isUnverified = false
    /// The seqs of the last `audit-verify` sent, for checking its answer.
    @ObservationIgnored private var lastAsked: [Int]?
    /// A frame carried a head below the highest seen, which an out-of-order frame or a lagging
    /// cache also does: the alarm it would raise, held back until a live `audit-hashes` answer
    /// agrees or disagrees. It fails closed: a refusal, a dropped connection, a reset or
    /// `confirmTimeout` without an answer raises it.
    public private(set) var doubt: AuditAlarm?
    @ObservationIgnored private var confirmTask: Task<Void, Never>?
    @ObservationIgnored private let confirmTimeout: Duration
    /// Where the alarm lines go (090346): the `audit` logger by default; a test passes its own.
    @ObservationIgnored private let logLine: (LogLevel, String) -> Void
    /// The frame being handled by `receive`, for the log lines; nil outside it (the timer).
    @ObservationIgnored private var currentFrame: String?
    @ObservationIgnored private var currentHead: (seq: Int, hash: String)?
    /// True from `show` until the new filter's first page: an `audit-appended` arriving
    /// meanwhile may be the old follow's, and is dropped (the page brings what it missed).
    @ObservationIgnored private var awaitingFirstPage = false
    /// The follows sent and not yet known accepted, oldest first, each with the generation of
    /// the `show` that sent it. A follow that is accepted gets no answer, but the harness
    /// answers in order, so the first page (or refusal) of a `show`'s query, which it sends
    /// after the follow, shows every follow up to that `show` was accepted (`resolveFollows`).
    /// A refusal belongs to the oldest one still here.
    @ObservationIgnored private var follows: [(generation: Int, filter: AuditFilter)] = []
    /// The latest follow known accepted (what the live end follows when none is waiting).
    @ObservationIgnored private var acceptedFollow = AuditFilter()
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let anchorChanged: (@MainActor (AuditAnchor) -> Void)?

    public init(
      anchor: AuditAnchor = AuditAnchor(), pageSize: Int = 200,
      now: @escaping () -> Date = Date.init, confirmTimeout: Duration = .seconds(10),
      logLine: ((LogLevel, String) -> Void)? = nil,
      anchorChanged: (@MainActor (AuditAnchor) -> Void)? = nil
    ) {
      self.confirmTimeout = confirmTimeout
      let logger = Logger(category: "audit")
      self.logLine =
        logLine ?? { level, text in
          if level >= .warning { logger.warning(text) } else { logger.info(text) }
        }
      self.anchor = anchor
      self.pageSize = pageSize
      self.now = now
      self.anchorChanged = anchorChanged
    }

    /// Sends inputs through `send`, which takes an `input`'s payload.
    public func connect(send: @escaping @MainActor (String) -> Void) {
      self.send = send
      verifiedThisConnection = false
      isUnverified = false
      awaitingVerify = false
      lastAsked = nil
    }

    /// Sends inputs to the audit session `session` of `client`. `refused` gets the harness's
    /// message if it refuses one.
    public func connect(
      client: HarnessClient, session: HarnessSessionID, refused: HarnessClient.Refusal? = nil
    ) {
      connect { payload in
        _ = client.sendInput(session: session, payload: payload, refused: refused)
      }
    }

    /// Stops sending (the session ended). What is held stays, until `reset()`.
    public func disconnect() {
      dropConfirm(reason: "disconnected")
      send = nil
      pending = []
      isLoading = false
      awaitingVerify = false
      lastAsked = nil
    }

    /// Whether `loadMore` would send a query.
    public var canLoadMore: Bool { next != nil && send != nil && !isLoading }

    /// The seen mark: the highest seq any client marked (0 when none, or the harness has no
    /// mark).
    public var seen: Int { chain?.seen ?? 0 }
    /// The notable entries above the mark: the badge, kept true by every frame (a watcher
    /// with no query open learns it from the snapshot and each `audit-appended`).
    public var unseen: Int { chain?.unseen ?? 0 }
    /// Whether the harness takes the phone's `audit-nano`: its `chain` carried `nano_seq`,
    /// which it sends only to an attach that named a `client_id`.
    public var offersNano: Bool { chain?.carriesNano == true }

    /// The entries held, as the filter shown means them to be seen (`entries` is what the harness
    /// sent). Fold these into rows (`AuditTrailRows.rows`), not `entries`. The harness applies
    /// `hide_routine` itself; this applies the Security preset's rule, which a filter can't say:
    /// an `approval` only when it has `grants`.
    public var visibleEntries: [AuditEntry] {
      guard AuditPreset.matching(filter) == .security else { return entries }
      return entries.filter { AuditPreset.security.keeps($0) }
    }
    /// The last `client_seq` the harness has written for this watcher's `client_id`; nil
    /// until a chain carries it.
    public var nanoSeq: Int? { chain?.nanoSeq }

    /// Sends the phone's nanoagent entries (`audit-nano`): a frame of `NanoAuditEntry.object`s
    /// as `AuditValue`s, in `client_seq` order, at most 50. Nothing is sent while not
    /// connected, or to a harness that doesn't take it (`offersNano`). The answer raises
    /// `nanoAnswers` and the chain's `nanoSeq`; a refusal raises `nanoRefusals`, and writes
    /// nothing, so the same frame goes again after a minute. Whether it was sent.
    @discardableResult
    public func reportNano(clientID: String, entries: [AuditValue]) -> Bool {
      guard let send, offersNano else { return false }
      send(HarnessAuditInput.nano(clientID: clientID, entries: entries).payload)
      return true
    }

    /// Reports a notification this client showed (`audit-notified`). Fire and forget: nothing
    /// is sent while not connected; a harness's refusal lands in `reportRefusal`. Whether it was sent.
    @discardableResult
    public func report(_ notified: AuditNotified) -> Bool {
      guard let send else { return false }
      send(HarnessAuditInput.notified(notified).payload)
      return true
    }

    /// Moves the shared seen mark up to `seq` (`audit-seen`), when it is above the mark held:
    /// opening the trail marks the newest entry shown
    /// (`markNewestSeen`). Every watcher gets the new chain. Whether it was sent.
    @discardableResult
    public func markSeen(upTo seq: Int) -> Bool {
      guard let send, seq > seen else { return false }
      send(HarnessAuditInput.seen(seq: seq).payload)
      return true
    }

    /// Marks the newest entry held seen; whether anything was sent. It does nothing until a
    /// page has arrived, so call it after the first page of the trail.
    @discardableResult
    public func markNewestSeen() -> Bool {
      entries.first.map { markSeen(upTo: $0.seq) } ?? false
    }

    /// Shows the log through `filter`: forgets the entries held, follows the filter's live
    /// end, and asks for the newest page. Does nothing while not connected.
    public func show(_ filter: AuditFilter) {
      guard send != nil else { return }
      shownPreset = nil
      self.filter = filter
      generation += 1
      entries = []
      next = nil
      awaitingFirstPage = true
      follows.append((generation, filter))
      followFilter = filter
      sendInput(.follow(filter: filter))
      query(before: nil)
    }

    /// Shows the log through a preset's filter (Releases and installs is the badge's own set,
    /// `notable`).
    public func show(_ preset: AuditPreset) {
      guard send != nil else { return }
      show(preset.filter)
      shownPreset = preset
    }

    /// The preset last shown through `show(_ preset:)`, kept while no filter was shown by hand.
    public private(set) var shownPreset: AuditPreset?

    /// Asks for the next older page of the filter shown.
    public func loadMore() {
      guard canLoadMore, let before = next else { return }
      query(before: before)
    }

    /// Asks for the hashes at these seqs (the answer runs the anchor's rules).
    public func verify(seqs: [Int]) {
      guard !seqs.isEmpty, send != nil else { return }
      awaitingVerify = true
      lastAsked = seqs
      sendInput(.verify(seqs: seqs))
    }

    private func query(before: Int?) {
      pending.append(generation)
      isLoading = true
      sendInput(.query(filter: filter, before: before, limit: pageSize))
    }

    private func sendInput(_ input: HarnessAuditInput) {
      refusal = nil
      send?(input.payload)
    }

    /// An `audit-error`: the refused request's wait is over. A query's page isn't coming (the
    /// harness answers in order, so the refusal is the oldest query waited for; once none of
    /// those left is the current filter's, the follow's entries stop waiting for a first
    /// page); a verify's hashes aren't, so the wait ends but the anchor stays frozen
    /// (`isUnverified`) until a verify is answered. A refused follow puts the follow filter
    /// back to the one before the latest `show`: a limit, since a follow that is accepted
    /// sends no answer, two quick shows whose first follow is refused leave it at the wrong
    /// one (the harness's follow runs, and the entries it brings are dropped until the next
    /// `show`). Whatever the kind, `refusal` says it, except a refused `notified` or `seen`,
    /// which go to `reportRefusal` (a report is fire and forget).
    private func refuse(_ kind: AuditRefusedKind, detail: String) -> Bool {
      logLine(.info, "audit request refused kind \(kind) frame \(currentFrame ?? "refused")")
      switch kind {
      case .notified, .seen, .nano:
        reportRefusal = AuditRefusal(kind: kind, detail: detail)
        if kind == .nano { nanoRefusals += 1 }
        return true
      default:
        break
      }
      refusal = AuditRefusal(kind: kind, detail: detail)
      switch kind {
      case .query:
        if !pending.isEmpty { resolveFollows(upTo: pending.removeFirst()) }
        if !pending.contains(generation) { awaitingFirstPage = false }
        isLoading = !pending.isEmpty
      case .verify:
        failConfirm(reason: "refused")
        awaitingVerify = false
        lastAsked = nil
        isUnverified = true
      case .follow:
        if !follows.isEmpty { follows.removeFirst() }
        followFilter = follows.last?.filter ?? acceptedFollow
      case .notified, .seen, .nano, .other:
        break
      }
      return true
    }

    /// Every follow sent by a `show` of `generation` or before has been accepted: its query
    /// was answered, and a refusal of the follow would have come first.
    private func resolveFollows(upTo generation: Int) {
      while let first = follows.first, first.generation <= generation {
        acceptedFollow = first.filter
        follows.removeFirst()
      }
      followFilter = follows.last?.filter ?? acceptedFollow
    }

    /// Takes an audit session's `event` payload; any other payload, and a type this client
    /// doesn't know, is not its business. Returns whether something held changed.
    @discardableResult
    public func receive(payload: String) -> Bool {
      guard let event = HarnessAuditEvent(payload: payload) else { return false }
      currentFrame = Self.frameName(event)
      defer {
        currentFrame = nil
        currentHead = nil
      }
      if case .refused(let kind, let detail) = event { return refuse(kind, detail: detail) }
      guard let chain = event.chain else { return false }
      currentHead = chain.head.map { (seq: $0.seq, hash: $0.hash) }
      var changed = chain != self.chain
      self.chain = chain
      switch event {
      case .snapshot:
        hasSnapshot = true
        changed = true
        checkAndRaise(chain)
        if !verifiedThisConnection, send != nil, !anchor.seqsToVerify.isEmpty {
          verifiedThisConnection = true
          verify(seqs: anchor.seqsToVerify)
        }
        observe(chain)
      case .page(let page, let cursor, _):
        let wanted = pending.isEmpty ? generation : pending.removeFirst()
        resolveFollows(upTo: wanted)
        isLoading = !pending.isEmpty
        if wanted == generation {
          changed = merge(page) || changed
          next = cursor
          awaitingFirstPage = false
        }
        changed = checkAndRaise(chain) || changed
        observe(chain)
      case .appended(let added, _):
        if !awaitingFirstPage && followFilter == filter { changed = merge(added) || changed }
        changed = checkAndRaise(chain) || changed
        observe(chain)
      case .seen:
        changed = checkAndRaise(chain) || changed
        observe(chain)
      case .nano:
        nanoAnswers += 1
        changed = true
        changed = checkAndRaise(chain) || changed
        observe(chain)
      case .hashes(let answers, _):
        awaitingVerify = false
        // This answer is the live word: what it raises is raised, and when it raises nothing
        // the doubt is settled.
        let held = doubt
        endConfirm()
        let raised = anchor.check(hashes: answers, chain: chain, asked: lastAsked, now: now())
        if raised.isEmpty {
          if let held { logAlarm("settled", held, level: .info, settled: "late-frame") }
          // An answer that covered every seq the anchor holds is the verification a refused
          // one did not give.
          let coversAnchor = lastAsked.map { Set(anchor.seqsToVerify).isSubset(of: $0) } ?? true
          if coversAnchor { isUnverified = false }
          // Stale restart alarms: the answer matched every stored hash and the live head has
          // passed each seen mark, so "deleted and started over" is disproved (132923).
          if coversAnchor, lastAsked?.isEmpty == false, let live = chain.head?.seq {
            let cleared = anchor.clearRestartAlarms(liveHead: live)
            for alarm in cleared { logAlarm("cleared", alarm, level: .info, settled: "live-answer") }
            if !cleared.isEmpty { anchorChanged?(anchor) }
          }
          if !isUnverified {
            let before = anchor
            anchor.observe(chain, day: today)
            if anchor != before { anchorChanged?(anchor) }
          }
        } else {
          raise(raised)
        }
        changed = true
      case .refused, .unknown:
        return false
      }
      return changed
    }

    /// Runs the anchor's rules on a frame's chain and raises what they find, except a lower
    /// head alone (`logRestarted`): that one may be an older frame arriving late, so it is
    /// confirmed first (`startConfirm`). Any other alarm raises it with the rest.
    @discardableResult
    private func checkAndRaise(_ chain: AuditChain) -> Bool {
      let raised = anchor.check(chain: chain, now: now())
      let onlyLower = !raised.isEmpty && raised.allSatisfy { alarm in
        if case .logRestarted = alarm { return true }
        return false
      }
      guard onlyLower, !isUnverified else { return raise(raised) }
      // Already held: nothing new to say (132923).
      if raised.allSatisfy({ anchor.alarms.contains($0) }) { return false }
      return startConfirm(raised[0])
    }

    /// Asks the harness for the hashes at the anchor's seqs: the answer's chain is the live
    /// word on the head. Fails closed, raising `alarm` at once, when it can't ask.
    private func startConfirm(_ alarm: AuditAlarm) -> Bool {
      if doubt != nil { return false }
      if !awaitingVerify {
        let seqs = anchor.seqsToVerify
        guard send != nil, !seqs.isEmpty else {
          // With an alarm already held there is one warning; don't add another (132923).
          if !anchor.alarms.isEmpty {
            logAlarm("dropped", alarm, level: .info, settled: "no-way-to-ask")
            return false
          }
          return raise([alarm], settled: "no-way-to-ask")
        }
        verifiedThisConnection = true
        verify(seqs: seqs)
      }
      doubt = alarm
      logAlarm("held", alarm, level: .info)
      confirmTask = Task { [weak self, confirmTimeout] in
        try? await Task.sleep(for: confirmTimeout)
        guard !Task.isCancelled else { return }
        self?.failConfirm(reason: "timed-out")
      }
      return true
    }

    /// A live answer came: the doubt is settled by what the answer raises, not here.
    private func endConfirm() {
      doubt = nil
      confirmTask?.cancel()
      confirmTask = nil
    }

    /// No live answer agreed: the held-back alarm is raised, unless an alarm is held
    /// already, which warns on its own.
    private func failConfirm(reason: String) {
      guard let alarm = doubt else { return }
      endConfirm()
      if !anchor.alarms.isEmpty {
        logAlarm("dropped", alarm, level: .info, settled: reason)
        return
      }
      raise([alarm], settled: reason)
    }

    /// The connection went: that is no verdict on the held-back alarm, so it is dropped
    /// without raising; the next connection checks again from a fresh snapshot (132923).
    private func dropConfirm(reason: String) {
      guard let alarm = doubt else { return }
      endConfirm()
      logAlarm("dropped", alarm, level: .info, settled: reason)
    }

    /// Keeps the alarms in the anchor, each once, and saves it when that changed it; whether
    /// it did.
    @discardableResult
    private func raise(_ raised: [AuditAlarm], settled: String = "direct") -> Bool {
      guard !raised.isEmpty else { return false }
      let before = anchor
      anchor.raise(raised)
      guard anchor != before else { return false }
      for alarm in raised where !before.alarms.contains(alarm) {
        logAlarm("raised", alarm, level: .warning, settled: settled)
      }
      anchorChanged?(anchor)
      return true
    }

    /// Writes one alarm line (`AuditAlarmLog.line`) with the frame being handled.
    private func logAlarm(
      _ event: String, _ alarm: AuditAlarm, level: LogLevel, settled: String? = nil
    ) {
      logLine(
        level,
        AuditAlarmLog.line(
          event: event, alarm: alarm, highest: anchor.highestSeq, head: currentHead,
          frame: currentFrame ?? "timer", settled: settled))
    }

    private static func frameName(_ event: HarnessAuditEvent) -> String {
      switch event {
      case .snapshot: "snapshot"
      case .page: "page"
      case .appended: "appended"
      case .hashes: "hashes"
      case .seen: "seen"
      case .nano: "nano"
      case .refused: "refused"
      case .unknown: "unknown"
      }
    }

    /// Takes a chain the anchor's own rules passed into the anchor, unless an alarm is held
    /// or the hashes it asked for have yet to be checked.
    private func observe(_ chain: AuditChain) {
      guard !awaitingVerify, !isUnverified, anchor.alarms.isEmpty,
        anchor.check(chain: chain, now: now()).isEmpty
      else {
        return
      }
      let before = anchor
      anchor.observe(chain, day: today)
      if anchor != before { anchorChanged?(anchor) }
    }

    /// Adds entries newest first, each seq once; whether any was new.
    private func merge(_ added: [AuditEntry]) -> Bool {
      let known = Set(entries.map(\.seq))
      var fresh: [AuditEntry] = []
      var seen = known
      for entry in added where seen.insert(entry.seq).inserted { fresh.append(entry) }
      guard !fresh.isEmpty else { return false }
      entries = (entries + fresh).sorted { $0.seq > $1.seq }
      return true
    }

    /// The UTC day, as the log's files are named.
    private var today: String {
      var calendar = Calendar(identifier: .gregorian)
      calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
      let c = calendar.dateComponents([.year, .month, .day], from: now())
      return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The human has looked into the alarms and accepts the log as it is now: clears them,
    /// and starts the anchor again from the latest chain. Without a chain (before the first
    /// frame of a connection, or after `reset()`) it does nothing and the alarms stay: there
    /// is nothing to start from.
    public func acknowledgeAlarms() {
      if let chain {
        anchor.rebase(to: chain, day: today)
        anchorChanged?(anchor)
      }
    }

    /// Forgets the entries and the chain: a new client, or a session that ended. The anchor
    /// stays, its alarms too (it is what the front end remembers between connections).
    public func reset() {
      dropConfirm(reason: "disconnected")
      chain = nil
      refusal = nil
      reportRefusal = nil
      isUnverified = false
      followFilter = filter
      follows = []
      acceptedFollow = filter
      entries = []
      next = nil
      hasSnapshot = false
      isLoading = false
      pending = []
      verifiedThisConnection = false
      awaitingVerify = false
      lastAsked = nil
      awaitingFirstPage = false
    }
  }
#endif
