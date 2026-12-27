import Foundation


/// What went wrong, in plain categories. No case carries the key, and messages that came from the provider have the key scrubbed out.
public enum NanoError: Error, Equatable, Sendable {
  /// The provider needs a key and none was given.
  case noKey
  /// The provider refused the key (401 or 403).
  case keyRefused
  /// The provider is rate-limiting or overloaded (429, 529, an `overloaded_error` in the stream); `retryAfter` is in seconds, when the provider said.
  case rateLimited(retryAfter: TimeInterval?)
  /// The conversation does not fit the model's context.
  case contextTooLong
  /// The connection failed or broke.
  case network(String)
  /// Anything else, with the provider's own message.
  case other(status: Int?, message: String)

  /// A sentence the user can read.
  public var userMessage: String {
    switch self {
    case .noKey:
      return "No API key is set for this provider."
    case .keyRefused:
      return "The provider refused the API key."
    case .rateLimited(let retryAfter):
      if let retryAfter, retryAfter >= 1 {
        return "The provider is busy or rate-limiting; try again in \(Int(retryAfter.rounded(.up))) seconds."
      }
      return "The provider is busy or rate-limiting; try again shortly."
    case .contextTooLong:
      return "The conversation is too long for this model."
    case .network(let message):
      return "Network problem: \(message)"
    case .other(_, let message):
      return message
    }
  }
}


extension NanoError: LocalizedError {
  public var errorDescription: String? { userMessage }
}


extension NanoError: CustomStringConvertible {
  public var description: String { userMessage }
}


/// The error body a provider sends, in either kind's shape: `{"error": {"type", "message", "code"}}`, `{"error": "text"}` or `{"message": "text"}`.
struct NanoAPIErrorDetail: Decodable, Equatable {
  var type: String?
  var message: String?
  var code: String?

  init(type: String? = nil, message: String? = nil, code: String? = nil) {
    self.type = type
    self.message = message
    self.code = code
  }

  private enum CodingKeys: String, CodingKey {
    case type, message, code
  }

  init(from decoder: Decoder) throws {
    if let text = try? decoder.singleValueContainer().decode(String.self) {
      self.init(message: text)
      return
    }
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let type = try? container.decodeIfPresent(String.self, forKey: .type)
    let message = try? container.decodeIfPresent(String.self, forKey: .message)
    var code = try? container.decodeIfPresent(String.self, forKey: .code)
    if code == nil, let number = try? container.decodeIfPresent(Int.self, forKey: .code) {
      code = String(number)
    }
    self.init(type: type, message: message, code: code)
  }
}


/// A whole error response: the detail sits under `error`, or at the top level.
private struct NanoAPIErrorEnvelope: Decodable {
  var error: NanoAPIErrorDetail?
  var message: String?
}


/// Turns what a provider says into a `NanoError`.
enum NanoErrorMapper {
  /// The longest provider message kept.
  static let messageLimit = 500

  /// The error for a non-success response.
  static func httpError(
    status: Int, headers: [String: String], body: String, kind: NanoProviderKind, secret: String?
  ) -> NanoError {
    let detail = detail(inBody: body)
    let retryAfter = headers.first { $0.key.lowercased() == "retry-after" }
      .flatMap { Double($0.value.trimmingCharacters(in: .whitespaces)) }
    return classify(
      status: status, detail: detail, fallback: body, retryAfter: retryAfter, kind: kind,
      secret: secret)
  }

  /// The error for an error event inside a stream.
  static func streamError(detail: NanoAPIErrorDetail, kind: NanoProviderKind) -> NanoError {
    classify(status: nil, detail: detail, fallback: "", retryAfter: nil, kind: kind, secret: nil)
  }

  static func classify(
    status: Int?, detail: NanoAPIErrorDetail?, fallback: String, retryAfter: TimeInterval?,
    kind: NanoProviderKind, secret: String?
  ) -> NanoError {
    let type = detail?.type?.lowercased() ?? ""
    let code = detail?.code?.lowercased() ?? ""
    if status == 401 || status == 403 { return .keyRefused }
    if status == 429 || status == 529 { return .rateLimited(retryAfter: retryAfter) }
    if ["authentication_error", "permission_error"].contains(type)
      || ["invalid_api_key", "401", "403"].contains(code)
    {
      return .keyRefused
    }
    if ["overloaded_error", "rate_limit_error"].contains(type)
      || ["rate_limit_exceeded", "429", "529"].contains(code)
    {
      return .rateLimited(retryAfter: retryAfter)
    }
    if isContextTooLong(kind: kind, status: status, detail: detail) { return .contextTooLong }
    var message = detail?.message ?? ""
    if message.isEmpty { message = String(fallback.prefix(messageLimit)) }
    message = message.trimmingCharacters(in: .whitespacesAndNewlines)
    if message.isEmpty {
      message = status.map { "The provider answered with status \($0)." } ?? "The provider reported an error."
    }
    return .other(status: status, message: scrub(String(message.prefix(messageLimit)), secret: secret))
  }

  /// Whether an error says the conversation did not fit. Each kind words it its own way.
  static func isContextTooLong(kind: NanoProviderKind, status: Int?, detail: NanoAPIErrorDetail?) -> Bool {
    if status == 413 { return true }
    if let status, ![400, 422].contains(status) { return false }
    let text = detail?.message?.lowercased() ?? ""
    let type = detail?.type?.lowercased() ?? ""
    let code = detail?.code?.lowercased() ?? ""
    switch kind {
    case .anthropic:
      return type == "request_too_large" || text.contains("prompt is too long")
        || text.contains("exceed context window") || text.contains("context window")
    case .openAICompatible:
      return code == "context_length_exceeded" || text.contains("maximum context length")
        || text.contains("context length") || text.contains("context window")
        || text.contains("context_length_exceeded") || text.contains("too many tokens")
        || text.contains("reduce the length")
    }
  }

  /// The error detail in a response body, when it parses.
  static func detail(inBody body: String) -> NanoAPIErrorDetail? {
    guard let data = body.data(using: .utf8),
      let envelope = try? JSONDecoder().decode(NanoAPIErrorEnvelope.self, from: data)
    else { return nil }
    if let error = envelope.error { return error }
    if let message = envelope.message { return NanoAPIErrorDetail(message: message) }
    return nil
  }

  /// The text with every occurrence of the key replaced.
  static func scrub(_ text: String, secret: String?) -> String {
    guard let secret, !secret.isEmpty else { return text }
    return text.replacingOccurrences(of: secret, with: "[key]")
  }

  /// Any error a transport or parser throws, as a `NanoError` with the key scrubbed out.
  static func wrap(_ error: Error, secret: String?) -> NanoError {
    if let nano = error as? NanoError {
      switch nano {
      case .network(let message): return .network(scrub(message, secret: secret))
      case .other(let status, let message):
        return .other(status: status, message: scrub(message, secret: secret))
      default: return nano
      }
    }
    return .network(scrub(error.localizedDescription, secret: secret))
  }
}
