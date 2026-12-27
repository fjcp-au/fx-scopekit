import Foundation
import MacsSharedCore

// One entry of MICA's conversation record, as protocol version 2's `history` event
// carries it: the segment entry minus `native` (core-private, never drawn), its tool
// output possibly cut to the replay's field cap. The record is specified in
// `docs/segment-format.md` in the fx-microharness repo; the replay in `docs/protocol.md`.
//
// Additive-first, like the wire: an unknown kind, or a known one missing its fields,
// decodes to `.unknown(kind:)` (a client draws nothing for it); unknown fields are
// ignored; a missing optional field takes its default.

public struct MicaRecordEntry: Equatable, Sendable {
  /// Its position in its segment: 1, 2, 3, … with no gaps.
  public var seq: Int
  /// When it happened: RFC 3339, local time with the offset, to the second.
  public var at: String
  /// A copy carried into a new segment by a compaction.
  public var kept: Bool
  /// The replay cut at least one of its tool-output strings; each cut string keeps its
  /// head and tail around a `[... N bytes left out ...]` marker.
  public var truncated: Bool
  /// The full byte length of each cut string, keyed by JSON Pointer (`/content`,
  /// `/arguments/new_string`).
  public var originalLengths: [String: Int]
  public var body: Body
  /// A recorded `[net: …]` notice's report (fx-microharness b35f239); nil on any other
  /// entry, and in an older record.
  public var net: NetReport?
  /// On a `user` entry the harness queued itself (fx-microprotocol 1.109.0,
  /// `docs/line-origin.md`): `mail`, its nudge to check macromail (`MicaOrigin.mail`), or a
  /// value this build doesn't know, kept as sent. Nil when the human typed it, and on
  /// every other entry; any value means "not typed by the human".
  public var origin: String?
  /// On a `user` entry whose harness sent its own lines apart from the human's words
  /// (fx-microprotocol 4.3.0, `docs/turn-context.md`): those lines, joined by newlines,
  /// without any tag (the restart note, `[session: …]`, the editor's lines or `[file: …]`,
  /// `[now: …]`, `[cwd: …]`). Then `.user(text:)` is the human's words alone. Nil when
  /// there are none (an empty string reads as none), and in an older record, where the
  /// lines are inside the text. Beside the body, like `origin`, so a `.user(text:)` pattern
  /// is unaffected.
  public var context: String?
  /// On an `assistant` entry, the usage of the request that made the reply (fx-microharness
  /// 3.19.0, `docs/core-design.md`): the figures the provider reported, as the live `usage`
  /// event has them. Nil on any other entry, in a record written before 3.19.0, and with a
  /// core that reports none (the claude core). Beside the body, like `net`, so an
  /// `.assistant(text:calls:)` pattern is unaffected.
  public var usage: MicaUsage?
  /// On a `tool_call` entry, where the call ran (fx-microprotocol 7.16.0): false on the host,
  /// true in the sandbox. Nil on any other entry, in an older record, and from a MICA that
  /// doesn't say. Beside the body, like `net`, so a `.toolCall` pattern is unaffected.
  public var sandboxed: Bool?

  public init(
    seq: Int, at: String, kept: Bool = false, truncated: Bool = false,
    originalLengths: [String: Int] = [:], body: Body, net: NetReport? = nil,
    origin: String? = nil, context: String? = nil, usage: MicaUsage? = nil,
    sandboxed: Bool? = nil
  ) {
    self.sandboxed = sandboxed
    self.seq = seq
    self.at = at
    self.kept = kept
    self.truncated = truncated
    self.originalLengths = originalLengths
    self.body = body
    self.net = net
    self.origin = origin
    self.context = context
    self.usage = usage
  }

  public enum Body: Equatable, Sendable {
    /// A session opened the conversation.
    case session(mica: String, core: String, provider: String)
    /// A message from the human to the model, as submitted.
    case user(text: String)
    /// One reply from the model; its `calls` tool calls follow it directly.
    case assistant(text: String, calls: Int)
    case toolCall(callID: String, tool: String, arguments: [String: MicaJSONValue])
    /// `show` (fx-microprotocol 8.1.0): the text the human was shown as it is, whole (a replay
    /// never cuts it); nil when the call showed none.
    case toolResult(
      callID: String, tool: String, ok: Bool, content: String, attachments: [String],
      show: ShownText? = nil)
    /// The human's answer at an `approve` gate.
    case approval(callID: String, subject: String, answer: String, approved: Bool)
    /// A `$` line, or a `$$` one (`shared`).
    case shell(command: String, output: String, code: Int, shared: Bool)
    case notice(text: String, voice: MicaVoice)
    /// Withdraws entry `of` from the model's context; the entry stays in the record.
    case retract(of: Int, reason: String)
    /// The first entry of every segment after the first; `kept` entries follow it as copies.
    case compaction(summary: String, core: String, kept: Int, preTokens: Int?, postTokens: Int?)
    /// A mark of the emergency provider (fx-microprotocol's `docs/emergency-provider.md`, "In
    /// the record"): the agent switched `on` or back `off`; `by` is an address, or `"felix"`. Not in
    /// context itself; a replay draws it as a `history` line.
    case emergency(state: EmergencyMark, provider: String, by: String)
    /// A compaction of the emergency context alone: `compaction` less `kept`. Context, not a mark
    /// only; a replay doesn't draw it.
    case emergencyCompaction(summary: String, core: String, preTokens: Int?, postTokens: Int?)
    /// The emergency context cleared (a replay draws it as a `history` line); `reason` when given.
    case emergencyClear(reason: String?)
    case unknown(kind: String)
  }

  /// The state an `emergency` entry marks. A state this build doesn't know makes the entry
  /// `unknown`.
  public enum EmergencyMark: String, Equatable, Sendable {
    case on, off
  }

  /// The entry `object` holds; nil without a string `kind`, an integer `seq` and a
  /// string `at`.
  public init?(object: [String: Any]) {
    let f = MicaMessage.Fields(object)
    guard let kind = f.string("kind"), let seq = f.int("seq"), let at = f.string("at")
    else { return nil }
    let lengths = (object["original_lengths"] as? [String: Any] ?? [:])
      .compactMapValues { ($0 as? NSNumber).flatMap { $0.isBoolean ? nil : $0.intValue } }
    self.init(
      seq: seq, at: at, kept: f.bool("kept") ?? false, truncated: f.bool("truncated") ?? false,
      originalLengths: lengths, body: Self.decode(kind: kind, f) ?? .unknown(kind: kind),
      net: f.object("net").flatMap(NetReport.init(object:)),
      origin: f.string("origin").flatMap { $0.isEmpty ? nil : $0 },
      context: f.string("context").flatMap { $0.isEmpty ? nil : $0 },
      usage: kind == "assistant" ? f.object("usage").map(MicaUsage.init(object:)) : nil,
      sandboxed: kind == "tool_call" ? f.bool("sandboxed") : nil)
  }

  private static func decode(kind: String, _ f: MicaMessage.Fields) -> Body? {
    switch kind {
    case "session":
      guard let mica = f.string("mica"), let core = f.string("core") else { return nil }
      return .session(mica: mica, core: core, provider: f.string("provider") ?? "")
    case "user":
      return f.string("text").map { .user(text: $0) }
    case "assistant":
      return .assistant(text: f.string("text") ?? "", calls: f.int("calls") ?? 0)
    case "tool_call":
      guard let callID = f.string("call_id"), let tool = f.string("tool") else { return nil }
      let arguments = f.object("arguments").map(MicaJSONValue.object(from:)) ?? [:]
      return .toolCall(callID: callID, tool: tool, arguments: arguments)
    case "tool_result":
      guard let callID = f.string("call_id"), let tool = f.string("tool"),
        let ok = f.bool("ok"), let content = f.string("content")
      else { return nil }
      return .toolResult(
        callID: callID, tool: tool, ok: ok, content: content, attachments: f.strings("attachments"),
        show: ShownText.decode(from: f))
    case "approval":
      guard let callID = f.string("call_id"), let subject = f.string("subject"),
        let approved = f.bool("approved")
      else { return nil }
      return .approval(
        callID: callID, subject: subject, answer: f.string("answer") ?? "", approved: approved)
    case "shell":
      guard let command = f.string("command"), let code = f.int("code") else { return nil }
      return .shell(
        command: command, output: f.string("output") ?? "", code: code,
        shared: f.bool("shared") ?? false)
    case "notice":
      guard let text = f.string("text") else { return nil }
      return .notice(text: text, voice: f.string("voice").flatMap(MicaVoice.init) ?? .plain)
    case "retract":
      guard let of = f.int("of") else { return nil }
      return .retract(of: of, reason: f.string("reason") ?? "")
    case "compaction":
      guard let summary = f.string("summary") else { return nil }
      return .compaction(
        summary: summary, core: f.string("core") ?? "", kept: f.int("kept") ?? 0,
        preTokens: f.int("pre_tokens"), postTokens: f.int("post_tokens"))
    case "emergency":
      guard let state = f.string("state").flatMap(EmergencyMark.init(rawValue:)) else { return nil }
      return .emergency(
        state: state, provider: f.string("provider") ?? "", by: f.string("by") ?? "")
    case "emergency_compaction":
      guard let summary = f.string("summary") else { return nil }
      return .emergencyCompaction(
        summary: summary, core: f.string("core") ?? "", preTokens: f.int("pre_tokens"),
        postTokens: f.int("post_tokens"))
    case "emergency_clear":
      return .emergencyClear(reason: f.string("reason").flatMap { $0.isEmpty ? nil : $0 })
    default: return nil
    }
  }
}

/// A JSON value, for the parts of the record that are free-form (a tool call's
/// arguments): MacsSharedCore's `ToolArgumentValue` (11 Nov), so the shared tool-row
/// formatting reads it as decoded here.
public typealias MicaJSONValue = ToolArgumentValue

extension MicaJSONValue {
  public init(any value: Any) {
    switch value {
    case let string as String: self = .string(string)
    case let number as NSNumber:
      self = number.isBoolean ? .bool(number.boolValue) : .number(number.doubleValue)
    case let array as [Any]: self = .array(array.map(MicaJSONValue.init(any:)))
    case let object as [String: Any]: self = .object(Self.object(from: object))
    default: self = .null
    }
  }

  static func object(from object: [String: Any]) -> [String: MicaJSONValue] {
    object.mapValues(MicaJSONValue.init(any:))
  }
}
