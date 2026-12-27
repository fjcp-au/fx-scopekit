import Foundation


/// The Anthropic Messages API, streaming.
public struct AnthropicClient: NanoProviderClient {
  public let provider: NanoProvider
  private let transport: any NanoTransport

  /// The API version header every request carries.
  public static let apiVersion = "2023-06-01"
  /// The most models asked for in one page.
  static let pageSize = 1000
  /// A guard against a provider that never stops paging.
  static let pageLimit = 20

  public init(provider: NanoProvider, transport: any NanoTransport = URLSessionNanoTransport()) {
    self.provider = provider
    self.transport = transport
  }

  // MARK: Streaming

  public func stream(
    _ conversation: NanoConversation, apiKey: String?, options: NanoOptions
  ) -> AsyncThrowingStream<NanoStreamEvent, Error> {
    let key: String?
    let request: URLRequest
    do {
      key = try NanoHTTP.resolveKey(apiKey, for: provider)
      request = try makeRequest(conversation, key: key, options: options)
    } catch {
      return NanoHTTP.failed(error)
    }
    return NanoStreamRunner.run(
      transport: transport, request: request, kind: .anthropic, secret: key
    ) { AnthropicStreamParser() }
  }

  func makeRequest(_ conversation: NanoConversation, key: String?, options: NanoOptions) throws -> URLRequest {
    var request = URLRequest(url: provider.endpoint("messages"))
    request.httpMethod = "POST"
    request.timeoutInterval = 60
    request.cachePolicy = .reloadIgnoringLocalCacheData
    applyHeaders(to: &request, key: key)
    request.setValue("application/json", forHTTPHeaderField: "content-type")
    request.setValue("text/event-stream", forHTTPHeaderField: "accept")
    request.httpBody = try Self.encoder.encode(body(for: conversation, options: options))
    return request
  }

  func body(for conversation: NanoConversation, options: NanoOptions) -> RequestBody {
    // Anthropic refuses an empty text block, so an empty message (an answer cut off before any text) is left out.
    let sent = conversation.messages.filter { !$0.text.isEmpty }
    let messages = sent.enumerated().map { index, message in
      let blocks = message.modelContent.blocks
      return RequestBody.Message(
        role: message.role.rawValue,
        content: blocks.enumerated().map { blockIndex, text in
          RequestBody.Block(
            text: text,
            // One cache breakpoint, on the last block of the last message: the whole conversation before it is read from the cache next turn.
            cacheControl: index == sent.count - 1 && blockIndex == blocks.count - 1
              ? RequestBody.CacheControl() : nil)
        })
    }
    let system = conversation.system.flatMap { $0.isEmpty ? nil : $0 }
    return RequestBody(
      model: conversation.model, maxTokens: options.maxTokens ?? NanoOptions.defaultMaxTokens,
      system: system, messages: messages)
  }

  struct RequestBody: Encodable {
    var model: String
    var maxTokens: Int
    var stream = true
    var system: String?
    var messages: [Message]

    struct Message: Encodable {
      var role: String
      var content: [Block]
    }

    struct Block: Encodable {
      var type = "text"
      var text: String
      var cacheControl: CacheControl?

      enum CodingKeys: String, CodingKey {
        case type, text
        case cacheControl = "cache_control"
      }
    }

    struct CacheControl: Encodable {
      var type = "ephemeral"
    }

    enum CodingKeys: String, CodingKey {
      case model, stream, system, messages
      case maxTokens = "max_tokens"
    }
  }

  private static var encoder: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return encoder
  }

  private func applyHeaders(to request: inout URLRequest, key: String?) {
    if let key { request.setValue(key, forHTTPHeaderField: "x-api-key") }
    request.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
  }

  // MARK: Models

  public func models(apiKey: String?) async throws -> [NanoModel] {
    let key = try NanoHTTP.resolveKey(apiKey, for: provider)
    var models: [NanoModel] = []
    var after: String?
    for _ in 0..<Self.pageLimit {
      let request = modelsRequest(key: key, after: after)
      let body: String
      do {
        body = try await NanoHTTP.successBody(
          try await transport.open(request), kind: .anthropic, secret: key)
      } catch {
        throw NanoErrorMapper.wrap(error, secret: key)
      }
      guard let data = body.data(using: .utf8), let page = try? JSONDecoder().decode(ModelsPage.self, from: data)
      else { throw NanoError.other(status: nil, message: "The model list was not understood.") }
      for item in page.data {
        models.append(
          NanoModel(id: item.id, displayName: item.displayName, created: Self.date(item.createdAt)))
      }
      guard page.hasMore == true, let last = page.lastID ?? page.data.last?.id else { break }
      after = last
    }
    return models
  }

  /// An RFC 3339 / ISO 8601 date-time, with or without fractional seconds; nil when it is neither.
  static func date(_ text: String?) -> Date? {
    guard let text = text?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = formatter.date(from: text) { return date }
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: text)
  }

  func modelsRequest(key: String?, after: String?) -> URLRequest {
    var components = URLComponents(url: provider.endpoint("models"), resolvingAgainstBaseURL: false)
    var items = [URLQueryItem(name: "limit", value: String(Self.pageSize))]
    if let after { items.append(URLQueryItem(name: "after_id", value: after)) }
    components?.queryItems = items
    var request = URLRequest(url: components?.url ?? provider.endpoint("models"))
    request.httpMethod = "GET"
    request.timeoutInterval = 60
    request.cachePolicy = .reloadIgnoringLocalCacheData
    applyHeaders(to: &request, key: key)
    return request
  }

  private struct ModelsPage: Decodable {
    var data: [Item]
    var hasMore: Bool?
    var lastID: String?

    struct Item: Decodable {
      var id: String
      var displayName: String?
      var createdAt: String?

      enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
        case createdAt = "created_at"
      }
    }

    enum CodingKeys: String, CodingKey {
      case data
      case hasMore = "has_more"
      case lastID = "last_id"
    }
  }
}


/// Reads an Anthropic stream: `message_start` (input usage), `content_block_delta` (text), `message_delta` (stop reason, output usage), `message_stop`, `error`, and `ping`, which it ignores along with anything unknown.
struct AnthropicStreamParser: NanoStreamParser {
  private var stopReason: NanoStopReason?
  private var usage = NanoUsage()
  private var finished = false

  mutating func feed(_ line: String) throws -> [NanoStreamEvent] {
    guard let payload = NanoSSE.payload(of: line), let data = payload.data(using: .utf8),
      let event = try? JSONDecoder().decode(Event.self, from: data)
    else { return [] }
    switch event.type {
    case "message_start":
      if let usage = event.message?.usage { self.usage = self.usage.merged(with: usage.value) }
      return []
    case "content_block_delta":
      guard event.delta?.type == "text_delta", let text = event.delta?.text, !text.isEmpty else { return [] }
      return [.text(text)]
    case "message_delta":
      if let reason = event.delta?.stopReason { stopReason = NanoStopReason(anthropic: reason) }
      if let usage = event.usage { self.usage = self.usage.merged(with: usage.value) }
      return []
    case "message_stop":
      return finish()
    case "error":
      throw NanoErrorMapper.streamError(
        detail: event.error ?? NanoAPIErrorDetail(message: "The provider reported an error."),
        kind: .anthropic)
    default:
      return []
    }
  }

  mutating func end() throws -> [NanoStreamEvent] {
    // A stream that gave its stop reason but lost the closing event is still a complete answer.
    stopReason == nil ? [] : finish()
  }

  private mutating func finish() -> [NanoStreamEvent] {
    guard !finished else { return [] }
    finished = true
    return [.finished(stopReason ?? .endTurn, usage.isEmpty ? nil : usage)]
  }

  private struct Event: Decodable {
    var type: String
    var message: Message?
    var delta: Delta?
    var usage: Usage?
    var error: NanoAPIErrorDetail?

    struct Message: Decodable {
      var usage: Usage?
    }

    struct Delta: Decodable {
      var type: String?
      var text: String?
      var stopReason: String?

      enum CodingKeys: String, CodingKey {
        case type, text
        case stopReason = "stop_reason"
      }
    }

    struct Usage: Decodable {
      var inputTokens: Int?
      var outputTokens: Int?
      var cacheReadInputTokens: Int?
      var cacheCreationInputTokens: Int?

      enum CodingKeys: String, CodingKey {
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case cacheReadInputTokens = "cache_read_input_tokens"
        case cacheCreationInputTokens = "cache_creation_input_tokens"
      }

      var value: NanoUsage {
        NanoUsage(
          inputTokens: inputTokens, outputTokens: outputTokens, cacheReadTokens: cacheReadInputTokens,
          cacheWriteTokens: cacheCreationInputTokens)
      }
    }
  }
}
