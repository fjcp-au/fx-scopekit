import Foundation

// fx-macromail's JSONL protocol, version 1: `fx-macromail run -r DIR` speaks it on stdin
// and stdout, one JSON object per line each way, tagged by `type` in kebab-case. The
// specification is "Protocol: JSONL over stdio" in the fx-macromail repo's
// `docs/technical-design.md`; `docs/protocol-fixtures.jsonl` there holds one example of
// every message, both directions (pinned here under Tests/, and drift-checked).
//
// A known type missing a field the mover always sends decodes to `.unknown` and is
// skipped, as does an unknown type; unknown fields are ignored. A field optional by
// design (fx-macromail omits those rather than sending null) is nil when absent. An
// unknown state or hold reason keeps its wire spelling.

/// The protocol version this client speaks; `hello` must carry it.
public let macromailProtocolVersion = 1

/// One line the mover wrote on stdout.
public enum MacromailEvent: Equatable, Sendable {
  /// Always the first line. `intervalSeconds` is how often the mover scans.
  case hello(version: String, protocolVersion: Int, intervalSeconds: Double)
  /// Every microbox the mover found: after startup and every restart (even when empty),
  /// and whenever one's state or counts change. Replaces the previous report.
  case microboxes([Microbox])
  case delivered(Delivery)
  /// A message the mover can't deliver yet: sent when it is first held, and again only
  /// when the reason changes. Always followed, eventually, by `delivered` or `withdrawn`
  /// for the same id.
  case held(Hold)
  /// A held message stopped being held without being delivered: it left the outbox, or
  /// its microbox stopped being `ok`.
  case withdrawn(id: String, path: String)
  /// Something the mover wants a human to know: a bad request, a failed restart.
  case error(message: String)
  /// The mover is stopping (stdin closed, a signal, or a failed restart); its exit follows.
  case bye
  case unknown(type: String)

  /// The event on `line`; nil when the line isn't a JSON object with a string `type`.
  public init?(line: String) {
    guard let object = JSONLine.object(line), let type = object["type"] as? String else {
      return nil
    }
    self = Self.decode(type: type, Fields(object)) ?? .unknown(type: type)
  }

  private static func decode(type: String, _ f: Fields) -> MacromailEvent? {
    switch type {
    case "hello":
      guard let p = f.int("protocol"), let v = f.string("version"),
        let interval = f.double("interval_seconds")
      else { return nil }
      return .hello(version: v, protocolVersion: p, intervalSeconds: interval)
    case "microboxes":
      guard let entries = f.objects("microboxes") else { return nil }
      return .microboxes(entries.compactMap { Microbox(Fields($0)) })
    case "delivered":
      guard let id = f.string("id"), let from = f.string("from"), let to = f.string("to"),
        let fromPath = f.string("from_path"), let toPath = f.string("to_path"),
        let at = f.string("at")
      else { return nil }
      return .delivered(
        Delivery(
          id: id, from: from, to: to, fromPath: fromPath, toPath: toPath, at: at,
          subject: f.string("subject"), inReplyTo: f.string("in_reply_to"),
          toMicrobox: f.string("to_microbox"), recipient: f.string("recipient"),
          fromConversation: f.string("from_conversation"),
          toConversation: f.string("to_conversation"), urgent: f.bool("urgent"),
          fromAgent: f.string("from_agent"), toAgent: f.string("to_agent")))
    case "held":
      guard let id = f.string("id"), let path = f.string("path"),
        let reason = f.string("reason")
      else { return nil }
      return .held(
        Hold(
          id: id, path: path, reason: HoldReason(wire: reason), detail: f.string("detail"),
          subject: f.string("subject"), inReplyTo: f.string("in_reply_to")))
    case "withdrawn":
      guard let id = f.string("id"), let path = f.string("path") else { return nil }
      return .withdrawn(id: id, path: path)
    case "error":
      return f.string("message").map { .error(message: $0) }
    case "bye": return .bye
    default: return nil
    }
  }
}

/// One microbox as the mover reports it.
public struct Microbox: Equatable, Sendable, Identifiable {
  /// The microspace holding the mailbox (`.microspace/mail/`), absolute.
  public var path: String
  /// Absent when the config has none, or none that's valid.
  public var address: String?
  public var state: MicroboxState
  /// Why the state isn't `ok`, when the mover says.
  public var detail: String?
  /// Messages in the outbox, held ones included.
  public var waiting: Int
  public var held: Int
  /// Messages in the inbox, whatever the box's state: its agent can read them
  /// regardless, so above 0 means the microspace has mail. It drops as the agent archives.
  public var inbox: Int
  /// The microspace's nominated mail recipient, a conversation id (`recipient` in its
  /// microspace config's `[mail]`); nil when none is set.
  public var recipient: String?
  /// Every message still in the inbox, oldest first, with its routing; empty when the
  /// inbox is.
  public var inboxMessages: [InboxMessage]

  public var id: String { path }

  public init(
    path: String, address: String? = nil, state: MicroboxState = .ok, detail: String? = nil,
    waiting: Int = 0, held: Int = 0, inbox: Int = 0, recipient: String? = nil,
    inboxMessages: [InboxMessage] = []
  ) {
    self.path = path
    self.address = address
    self.state = state
    self.detail = detail
    self.waiting = waiting
    self.held = held
    self.inbox = inbox
    self.recipient = recipient
    self.inboxMessages = inboxMessages
  }

  fileprivate init?(_ f: Fields) {
    // `address`, `detail` and `recipient` are sent only when there is one.
    guard let path = f.string("path"), let state = f.string("state"),
      let waiting = f.int("waiting"), let held = f.int("held"), let inbox = f.int("inbox"),
      let messages = f.objects("inbox_messages")
    else { return nil }
    self.init(
      path: path, address: f.string("address"), state: MicroboxState(wire: state),
      detail: f.string("detail"), waiting: waiting, held: held, inbox: inbox,
      recipient: f.string("recipient"),
      inboxMessages: messages.compactMap { InboxMessage(Fields($0)) })
  }
}

/// One message in a microbox's inbox, as `microboxes` reports it: enough to route it to a
/// conversation (fx-macromail 0.3.0). A message whose envelope can't be read has only its id.
public struct InboxMessage: Equatable, Sendable, Identifiable {
  public var id: String
  /// The sending conversation (`from-conversation` on the message).
  public var fromConversation: String?
  /// For a reply, the conversation that sent the request (`to-conversation`).
  public var toConversation: String?
  /// The message's first H1, when it has one; nil from a mover that doesn't send it.
  public var subject: String?
  /// The sender marked it urgent; sent only when it is, so nil also from an older mover
  /// (`isUrgent` reads both as not urgent when false or absent).
  public var urgent: Bool?
  /// The `from-agent` and `to-agent` headers (`CODE/NAME`), for readers; nil when the message
  /// or the mover doesn't have them (old mail has neither).
  public var fromAgent: String?
  public var toAgent: String?

  /// Whether it is urgent: `urgent` is true.
  public var isUrgent: Bool { urgent == true }

  public init(
    id: String, fromConversation: String? = nil, toConversation: String? = nil,
    subject: String? = nil, urgent: Bool? = nil, fromAgent: String? = nil,
    toAgent: String? = nil
  ) {
    self.id = id
    self.fromConversation = fromConversation
    self.toConversation = toConversation
    self.subject = subject
    self.urgent = urgent
    self.fromAgent = fromAgent
    self.toAgent = toAgent
  }

  fileprivate init?(_ f: Fields) {
    guard let id = f.string("id") else { return nil }
    self.init(
      id: id, fromConversation: f.string("from_conversation"),
      toConversation: f.string("to_conversation"), subject: f.string("subject"),
      urgent: f.bool("urgent"), fromAgent: f.string("from_agent"),
      toAgent: f.string("to_agent"))
  }
}

public enum MicroboxState: Hashable, Sendable {
  /// Its outbox moved by this mover, its inbox deliverable.
  case ok
  /// Config unreadable, address invalid, or the mail folders can't be made.
  case badConfig
  /// Another microbox has the same address; neither sends nor receives.
  case duplicateAddress
  /// Another mover is moving this outbox; the inbox is still deliverable.
  case locked
  /// The mailbox (`.microspace/mail/`) has gone since the last walk.
  case missing
  case other(String)

  public init(wire: String) {
    self =
      switch wire {
      case "ok": .ok
      case "bad-config": .badConfig
      case "duplicate-address": .duplicateAddress
      case "locked": .locked
      case "missing": .missing
      default: .other(wire)
      }
  }

  public var wire: String {
    switch self {
    case .ok: "ok"
    case .badConfig: "bad-config"
    case .duplicateAddress: "duplicate-address"
    case .locked: "locked"
    case .missing: "missing"
    case .other(let wire): wire
    }
  }
}

/// A message moved from a sender's outbox to a recipient's inbox.
public struct Delivery: Equatable, Sendable {
  /// The message's file name, opaque (`<timestamp>-<from>-<to>.md` by convention).
  public var id: String
  public var from: String
  public var to: String
  /// The sender's copy, now in its `archive/`.
  public var fromPath: String
  /// The recipient's copy, in its `inbox/`.
  public var toPath: String
  /// When, as the mover wrote it: local ISO 8601 with an offset.
  public var at: String
  /// The message's first H1, when it has one (fx-macromail 0.1.2).
  public var subject: String?
  /// The id of the message this one answers, when it's a reply (fx-macromail 0.1.2).
  public var inReplyTo: String?
  /// Routing, each sent only when known: the recipient's microbox directory (its
  /// microspace); its nominated recipient conversation as of this scan; the sending
  /// conversation; and, for a reply, the conversation that sent the request. MACS routes
  /// to `toConversation`, else `recipient`, else the first listed.
  public var toMicrobox: String?
  public var recipient: String?
  public var fromConversation: String?
  public var toConversation: String?
  /// The `from-agent` and `to-agent` headers (`CODE/NAME`), for readers; nil when absent
  /// (old mail, or a mover that doesn't send them). `to-agent` is the agent routing resolved.
  public var fromAgent: String?
  public var toAgent: String?
  /// The sender marked it urgent (fx-macromail's `--urgent`): sent only when it is; nil from
  /// a mover that doesn't know the field, which reads as not urgent (`isUrgent`).
  public var urgent: Bool?

  /// Whether it is urgent: `urgent` is true.
  public var isUrgent: Bool { urgent == true }

  public init(
    id: String, from: String, to: String, fromPath: String, toPath: String, at: String,
    subject: String? = nil, inReplyTo: String? = nil, toMicrobox: String? = nil,
    recipient: String? = nil, fromConversation: String? = nil, toConversation: String? = nil,
    urgent: Bool? = nil, fromAgent: String? = nil, toAgent: String? = nil
  ) {
    self.urgent = urgent
    self.fromAgent = fromAgent
    self.toAgent = toAgent
    self.id = id
    self.from = from
    self.to = to
    self.fromPath = fromPath
    self.toPath = toPath
    self.at = at
    self.subject = subject
    self.inReplyTo = inReplyTo
    self.toMicrobox = toMicrobox
    self.recipient = recipient
    self.fromConversation = fromConversation
    self.toConversation = toConversation
  }

  /// `at` as a date; nil when it doesn't parse.
  public var date: Date? { ISO8601.date(at) }
}

/// A message waiting in its outbox because the mover can't deliver it yet.
public struct Hold: Equatable, Sendable {
  public var id: String
  /// The message in the sender's `outbox/`.
  public var path: String
  public var reason: HoldReason
  public var detail: String?
  /// As on `Delivery`; neither is sent when the envelope can't be read.
  public var subject: String?
  public var inReplyTo: String?

  public init(
    id: String, path: String, reason: HoldReason, detail: String? = nil,
    subject: String? = nil, inReplyTo: String? = nil
  ) {
    self.id = id
    self.path = path
    self.reason = reason
    self.detail = detail
    self.subject = subject
    self.inReplyTo = inReplyTo
  }

  /// "unknown address: no microbox has the address 'isos'" — the reason in words, and
  /// the mover's detail when it gave one.
  public var explanation: String {
    detail.map { "\(reason.label): \($0)" } ?? reason.label
  }
}

public enum HoldReason: Hashable, Sendable {
  /// No front matter, a line that isn't `key: value`, not UTF-8, or a required key missing.
  case badEnvelope
  /// `from` isn't the sending microbox's address.
  case wrongSender
  /// `to` isn't the address of any microbox the mover found.
  case unknownAddress
  /// The recipient has a problem (a duplicate address, or now broken or missing).
  case recipientDown
  case selfAddressed
  /// A different file with that name is already where the message would go.
  case collision
  /// A file operation failed; the detail carries the OS error.
  case ioError
  case other(String)

  public init(wire: String) {
    self =
      switch wire {
      case "bad-envelope": .badEnvelope
      case "wrong-sender": .wrongSender
      case "unknown-address": .unknownAddress
      case "recipient-down": .recipientDown
      case "self-addressed": .selfAddressed
      case "collision": .collision
      case "io-error": .ioError
      default: .other(wire)
      }
  }

  public var wire: String {
    switch self {
    case .badEnvelope: "bad-envelope"
    case .wrongSender: "wrong-sender"
    case .unknownAddress: "unknown-address"
    case .recipientDown: "recipient-down"
    case .selfAddressed: "self-addressed"
    case .collision: "collision"
    case .ioError: "io-error"
    case .other(let wire): wire
    }
  }

  /// The wire spelling in words: `unknown-address` reads "unknown address".
  public var label: String { wire.replacingOccurrences(of: "-", with: " ") }
}

/// One line MACS writes on the mover's stdin. Closing stdin (not a request) stops it.
public enum MacromailRequest: Equatable, Sendable {
  /// Redo startup: re-read the settings file and every config, walk again, report the
  /// microboxes. Sent when the window's microspaces change, and by the pane's Restart.
  case restart
  /// Scan now rather than at the next interval: the pane's Deliver Now.
  case collectDeliver

  /// The line as written on the wire, without its newline.
  public var wireLine: String {
    switch self {
    case .restart: #"{"type":"restart"}"#
    case .collectDeliver: #"{"type":"collect-deliver"}"#
    }
  }

  /// The request on `line`, as the mover reads it; nil for anything else. The fixtures'
  /// inbound lines are checked with it (and a stand-in mover could use it).
  public init?(line: String) {
    switch JSONLine.object(line)?["type"] as? String {
    case "restart": self = .restart
    case "collect-deliver": self = .collectDeliver
    default: return nil
    }
  }
}

/// What a mover process produced, as `MacromailSession` delivers it.
public enum MacromailOutput: Equatable, Sendable {
  /// A protocol line.
  case message(MacromailEvent)
  /// A stdout line that isn't protocol (a login shell's dotfile chatter, say).
  case stray(String)
  /// A stderr line: the mover's own words for a human (why it wouldn't start, a
  /// traceback), or the shell's.
  case diagnostic(String)
  /// The process ended (nil code: killed by a signal). Always the last output.
  case exited(Int32?)
}

enum JSONLine {
  static func object(_ line: String) -> [String: Any]? {
    guard let data = line.data(using: .utf8) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
  }
}

/// Typed reads of a decoded object. JSONSerialization hands numbers and booleans over as
/// NSNumber, so `int` and `double` refuse a boolean.
struct Fields {
  let object: [String: Any]
  init(_ object: [String: Any]) { self.object = object }

  func string(_ key: String) -> String? { object[key] as? String }

  /// A JSON `true` or `false`; nil for anything else (a number is not a boolean).
  func bool(_ key: String) -> Bool? {
    guard let number = object[key] as? NSNumber, number.isBoolean else { return nil }
    return number.boolValue
  }

  func objects(_ key: String) -> [[String: Any]]? {
    (object[key] as? [Any]).map { $0.compactMap { $0 as? [String: Any] } }
  }

  func int(_ key: String) -> Int? {
    guard let number = object[key] as? NSNumber, !number.isBoolean else { return nil }
    return number.intValue
  }

  func double(_ key: String) -> Double? {
    guard let number = object[key] as? NSNumber, !number.isBoolean else { return nil }
    return number.doubleValue
  }
}

extension NSNumber {
  /// True for a JSON `true`/`false` rather than a number. Foundation backs booleans with
  /// a distinct CFBoolean on Darwin; on Linux the objCType says "c" (char) for them.
  fileprivate var isBoolean: Bool {
    #if canImport(Darwin)
      return CFGetTypeID(self) == CFBooleanGetTypeID()
    #else
      return String(cString: objCType) == "c"
    #endif
  }
}

enum ISO8601 {
  /// A timestamp with an offset, with or without fractional seconds.
  static func date(_ text: String) -> Date? {
    if let date = try? Date(text, strategy: .iso8601) { return date }
    return try? Date(
      text,
      strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
  }
}
