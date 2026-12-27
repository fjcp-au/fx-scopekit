import Foundation


// What a nanoagent reports to the audit trail (fx-microprotocol 6.1.0's `nano` entries,
// `docs/audit-log.md`; design `docs/audit-trail-nanoagents-design.md` in fx-agents-arch). The
// entries here are the phone's own, before the harness adds its fields (`client`,
// `client_name`, `remote`, `client_id`): the event, its place in the phone's own count
// (`client_seq`) and time (`client_at`), the conversation and the answer's number in it, and
// the event's fields.
//
// Privacy is in the shape: a prompt or an answer is a size (`bytes`), never its text; a title
// is passed only when the user named the conversation; the text a kind keeps (`why`, `message`)
// is capped at `textMax`, and nothing else takes text.


/// One field of a nano entry: text, a whole number or a flag.
public enum NanoAuditField: Codable, Equatable, Hashable, Sendable {
  case string(String)
  case int(Int)
  case bool(Bool)

  public init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let flag = try? container.decode(Bool.self) {
      self = .bool(flag)
    } else if let number = try? container.decode(Int.self) {
      self = .int(number)
    } else {
      self = .string(try container.decode(String.self))
    }
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .string(let text): try container.encode(text)
    case .int(let number): try container.encode(number)
    case .bool(let flag): try container.encode(flag)
    }
  }

  var foundation: Any {
    switch self {
    case .string(let text): text
    case .int(let number): number
    case .bool(let flag): flag
    }
  }
}


/// How a prompt was sent: plain chat, with a repo attached, or in the car.
public enum NanoAuditMode: String, Codable, Equatable, Sendable {
  case chat
  case repo
  case car
}


/// How an answer ended.
public enum NanoAuditAnswerOutcome: String, Codable, Equatable, Sendable {
  case done
  case cutOff = "cut-off"
  case stopped
  case failed
}


/// How the push question was answered. `stopped` is a Stop, `dismissed` a swipe-away and
/// `replaced` a newer question; the last three count as Cancel.
public enum NanoAuditPushOutcome: String, Codable, Equatable, Sendable {
  case allowed
  case cancelled
  case stopped
  case dismissed
  case replaced
}


/// One entry the phone reports, as the `audit-nano` input carries it.
public struct NanoAuditEntry: Codable, Equatable, Sendable {
  /// The longest text a kind keeps (a title, a failure's words, a commit message), in
  /// characters; the harness caps it again.
  public static let textMax = 120

  /// `prompt`, `answer`, `tool-call`, `asked`, `ended` or `shown`. Never `dropped`: the
  /// harness writes that one itself.
  public var event: String
  /// The phone's own count, from 1; 0 until the outbox numbers the entry.
  public var clientSeq: Int
  /// When it happened, by the phone's clock, with its offset (`2026-11-24 14:00:03+11:00`);
  /// empty until the outbox stamps the entry.
  public var clientAt: String
  /// The conversation's id.
  public var nano: String
  /// The answer's number in the conversation: its prompt, its tool calls, its push
  /// question, its notification and the answer itself share it. A retry has a new number.
  public var answer: Int
  /// The rest of the event's fields, by their wire names.
  public var fields: [String: NanoAuditField]

  public init(
    event: String, nano: String, answer: Int, fields: [String: NanoAuditField] = [:],
    clientSeq: Int = 0, clientAt: String = ""
  ) {
    self.event = event
    self.clientSeq = clientSeq
    self.clientAt = clientAt
    self.nano = nano
    self.answer = answer
    self.fields = fields
  }

  /// The entry as the wire writes it, in the `audit-nano` frame's `entries`.
  public var object: [String: Any] {
    var object: [String: Any] = fields.mapValues(\.foundation)
    object["event"] = event
    object["client_seq"] = clientSeq
    object["client_at"] = clientAt
    object["nano"] = nano
    object["answer"] = answer
    return object
  }

  /// `text` as a kind may keep it: at most `textMax` characters.
  public static func capped(_ text: String) -> String {
    text.count <= textMax ? text : String(text.prefix(textMax))
  }

  // MARK: The events

  /// The user sent a message (`send`, `retry`). `title` is the conversation's name when the user
  /// gave it one, never the first message's line. `bytes` is the prompt's size.
  public static func prompt(
    nano: String, answer: Int, title: String? = nil, provider: String, model: String,
    repo: String? = nil, mode: NanoAuditMode, bytes: Int, retry: Bool = false
  ) -> NanoAuditEntry {
    var fields: [String: NanoAuditField] = [
      "provider": .string(provider), "model": .string(model), "mode": .string(mode.rawValue),
      "bytes": .int(max(bytes, 0)),
    ]
    if let repo { fields["repo"] = .string(repo) }
    if retry { fields["retry"] = .bool(true) }
    return make("prompt", nano, answer, title, fields)
  }

  /// The answer ended. `bytes` is its size, never its text; `why` is a failure's short words.
  public static func answered(
    nano: String, answer: Int, title: String? = nil, outcome: NanoAuditAnswerOutcome,
    why: String? = nil, bytes: Int, toolCalls: Int = 0, inputTokens: Int? = nil,
    outputTokens: Int? = nil, ms: Int
  ) -> NanoAuditEntry {
    var fields: [String: NanoAuditField] = [
      "outcome": .string(outcome.rawValue), "bytes": .int(max(bytes, 0)),
      "tool_calls": .int(max(toolCalls, 0)), "ms": .int(max(ms, 0)),
    ]
    if let why, !why.isEmpty { fields["why"] = .string(capped(why)) }
    if let inputTokens { fields["input_tokens"] = .int(max(inputTokens, 0)) }
    if let outputTokens { fields["output_tokens"] = .int(max(outputTokens, 0)) }
    return make("answer", nano, answer, title, fields)
  }

  /// A repo tool ran. `bytes` is the content written or read, never the content; `message` is
  /// `git_commit`'s own message; `waiting` is a commit left waiting on Working Copy.
  public static func toolCall(
    nano: String, answer: Int, title: String? = nil, tool: String, path: String? = nil,
    bytes: Int? = nil, message: String? = nil, ok: Bool, waiting: Bool = false
  ) -> NanoAuditEntry {
    var fields: [String: NanoAuditField] = ["tool": .string(tool), "ok": .bool(ok)]
    if let path, !path.isEmpty { fields["path"] = .string(path) }
    if let bytes { fields["bytes"] = .int(max(bytes, 0)) }
    if let message, !message.isEmpty { fields["message"] = .string(capped(message)) }
    if waiting { fields["waiting"] = .bool(true) }
    return make("tool-call", nano, answer, title, fields)
  }

  /// The push question is shown. `ask` is the question's id, `message` the last commit's.
  public static func asked(
    nano: String, answer: Int, title: String? = nil, ask: String, repo: String? = nil,
    message: String? = nil
  ) -> NanoAuditEntry {
    var fields: [String: NanoAuditField] = ["ask": .string(ask)]
    if let repo, !repo.isEmpty { fields["repo"] = .string(repo) }
    if let message, !message.isEmpty { fields["message"] = .string(capped(message)) }
    return make("asked", nano, answer, title, fields)
  }

  /// The push question is answered.
  public static func ended(
    nano: String, answer: Int, title: String? = nil, ask: String, outcome: NanoAuditPushOutcome,
    waitedMs: Int
  ) -> NanoAuditEntry {
    make(
      "ended", nano, answer, title,
      [
        "ask": .string(ask), "outcome": .string(outcome.rawValue),
        "waited_ms": .int(max(waitedMs, 0)),
      ])
  }

  /// An answer's notification went out. `bodyBytes` is the preview's size: its text is an
  /// excerpt of the answer, so it is never stored.
  public static func shown(
    nano: String, answer: Int, title: String? = nil, bodyBytes: Int
  ) -> NanoAuditEntry {
    make("shown", nano, answer, title, ["body_bytes": .int(max(bodyBytes, 0))])
  }

  private static func make(
    _ event: String, _ nano: String, _ answer: Int, _ title: String?,
    _ fields: [String: NanoAuditField]
  ) -> NanoAuditEntry {
    var fields = fields
    if let title, !title.trimmingCharacters(in: .whitespaces).isEmpty {
      fields["title"] = .string(capped(title))
    }
    return NanoAuditEntry(event: event, nano: nano, answer: answer, fields: fields)
  }
}
