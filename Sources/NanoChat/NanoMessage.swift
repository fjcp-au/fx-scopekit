import Foundation


public enum NanoRole: String, Codable, Sendable {
  case user
  case assistant
}


/// Why an answer ended, in one vocabulary for both kinds of provider.
public enum NanoStopReason: String, Codable, Equatable, Sendable {
  /// The model finished its answer.
  case endTurn = "end_turn"
  /// The answer hit the token limit.
  case maxTokens = "max_tokens"
  /// The model declined, or the provider's filter stopped it.
  case refusal
  /// Anything else the provider reports.
  case other

  /// From an Anthropic `stop_reason`.
  init(anthropic reason: String?) {
    switch reason {
    case "end_turn", "stop_sequence": self = .endTurn
    case "max_tokens": self = .maxTokens
    case "refusal": self = .refusal
    default: self = .other
    }
  }

  /// From an OpenAI-compatible `finish_reason`.
  init(openAI reason: String?) {
    switch reason {
    case "stop": self = .endTurn
    case "length": self = .maxTokens
    case "content_filter": self = .refusal
    default: self = .other
    }
  }
}


/// Token counts a provider reports; each is nil when the provider did not say.
public struct NanoUsage: Codable, Equatable, Sendable {
  public var inputTokens: Int?
  public var outputTokens: Int?
  /// Tokens read from the prompt cache (Anthropic).
  public var cacheReadTokens: Int?
  /// Tokens written to the prompt cache (Anthropic).
  public var cacheWriteTokens: Int?

  public init(
    inputTokens: Int? = nil, outputTokens: Int? = nil, cacheReadTokens: Int? = nil,
    cacheWriteTokens: Int? = nil
  ) {
    self.inputTokens = inputTokens
    self.outputTokens = outputTokens
    self.cacheReadTokens = cacheReadTokens
    self.cacheWriteTokens = cacheWriteTokens
  }

  /// This usage with every count the other one gives laid over it.
  func merged(with other: NanoUsage) -> NanoUsage {
    NanoUsage(
      inputTokens: other.inputTokens ?? inputTokens,
      outputTokens: other.outputTokens ?? outputTokens,
      cacheReadTokens: other.cacheReadTokens ?? cacheReadTokens,
      cacheWriteTokens: other.cacheWriteTokens ?? cacheWriteTokens)
  }

  var isEmpty: Bool {
    inputTokens == nil && outputTokens == nil && cacheReadTokens == nil && cacheWriteTokens == nil
  }
}


/// One message of a conversation.
public struct NanoMessage: Codable, Equatable, Identifiable, Sendable {
  public var id: UUID
  public var role: NanoRole
  public var text: String
  public var created: Date
  /// True for an answer that was cut short: cancelled, or the stream broke. What came is kept.
  public var cutOff: Bool
  public var stopReason: NanoStopReason?
  public var usage: NanoUsage?
  /// The app's own lines for the model (such as `nowLine`), stored when the message is sent so a past message always renders the same and the prompt cache holds. Never shown: a transcript shows `text` only. A file written before this field has none.
  public var context: String?

  public init(
    id: UUID = UUID(), role: NanoRole, text: String, created: Date = Date(), cutOff: Bool = false,
    stopReason: NanoStopReason? = nil, usage: NanoUsage? = nil, context: String? = nil
  ) {
    self.context = context
    self.id = id
    self.role = role
    self.text = text
    self.created = created
    self.cutOff = cutOff
    self.stopReason = stopReason
    self.usage = usage
  }

  /// A user message.
  public static func user(_ text: String, created: Date = Date(), context: String? = nil) -> NanoMessage {
    NanoMessage(role: .user, text: text, created: created, context: context)
  }
}
