import Foundation


/// An OpenAI-compatible chat-completions API (OpenAI, OpenRouter, a local server), streaming.
public struct OpenAICompatibleClient: NanoProviderClient {
  public let provider: NanoProvider
  private let transport: any NanoTransport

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
      transport: transport, request: request, kind: .openAICompatible, secret: key
    ) { OpenAIStreamParser() }
  }

  func makeRequest(_ conversation: NanoConversation, key: String?, options: NanoOptions) throws -> URLRequest {
    var request = URLRequest(url: provider.endpoint("chat/completions"))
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
    var messages: [RequestBody.Message] = []
    if let system = conversation.system, !system.isEmpty {
      messages.append(RequestBody.Message(role: "system", content: system))
    }
    for message in conversation.messages where !message.text.isEmpty {
      messages.append(RequestBody.Message(role: message.role.rawValue, content: message.modelContent.text))
    }
    return RequestBody(model: conversation.model, messages: messages, maxTokens: options.maxTokens)
  }

  struct RequestBody: Encodable {
    var model: String
    var messages: [Message]
    var stream = true
    var streamOptions = StreamOptions()
    var maxTokens: Int?

    struct Message: Encodable {
      var role: String
      var content: String
    }

    /// Asks for a final chunk with the token counts.
    struct StreamOptions: Encodable {
      var includeUsage = true

      enum CodingKeys: String, CodingKey {
        case includeUsage = "include_usage"
      }
    }

    enum CodingKeys: String, CodingKey {
      case model, messages, stream
      case streamOptions = "stream_options"
      case maxTokens = "max_tokens"
    }
  }

  private static var encoder: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return encoder
  }

  private func applyHeaders(to request: inout URLRequest, key: String?) {
    if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "authorization") }
  }

  // MARK: Models

  public func models(apiKey: String?) async throws -> [NanoModel] {
    let key = try NanoHTTP.resolveKey(apiKey, for: provider)
    var request = URLRequest(url: provider.endpoint("models"))
    request.httpMethod = "GET"
    request.timeoutInterval = 60
    request.cachePolicy = .reloadIgnoringLocalCacheData
    applyHeaders(to: &request, key: key)
    let body: String
    do {
      body = try await NanoHTTP.successBody(
        try await transport.open(request), kind: .openAICompatible, secret: key)
    } catch {
      throw NanoErrorMapper.wrap(error, secret: key)
    }
    guard let data = body.data(using: .utf8), let list = try? JSONDecoder().decode(ModelsList.self, from: data)
    else { throw NanoError.other(status: nil, message: "The model list was not understood.") }
    // These providers list in no useful order, so the list is sorted by id.
    var models: [NanoModel] = []
    for item in list.data {
      var created: Date?
      if let seconds = item.created { created = Date(timeIntervalSince1970: seconds) }
      models.append(NanoModel(id: item.id, displayName: item.name, created: created))
    }
    return models.sorted { $0.id < $1.id }
  }

  private struct ModelsList: Decodable {
    var data: [Item]

    struct Item: Decodable {
      var id: String
      var name: String?
      var created: Double?

      enum CodingKeys: String, CodingKey {
        case id, name, created
      }

      init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try? container.decodeIfPresent(String.self, forKey: .name)
        created = try? container.decodeIfPresent(Double.self, forKey: .created)
      }
    }
  }
}


/// Reads a chat-completions stream: `data:` chunks with `choices[0].delta.content`, a `finish_reason`, an optional usage chunk, and `data: [DONE]`.
struct OpenAIStreamParser: NanoStreamParser {
  private var stopReason: NanoStopReason?
  private var usage = NanoUsage()
  private var finished = false

  mutating func feed(_ line: String) throws -> [NanoStreamEvent] {
    guard let payload = NanoSSE.payload(of: line) else { return [] }
    if payload.trimmingCharacters(in: .whitespaces) == "[DONE]" { return finish() }
    guard let data = payload.data(using: .utf8),
      let chunk = try? JSONDecoder().decode(Chunk.self, from: data)
    else { return [] }
    if let error = chunk.error {
      throw NanoErrorMapper.streamError(detail: error, kind: .openAICompatible)
    }
    if let reported = chunk.usage { usage = usage.merged(with: reported.value) }
    var events: [NanoStreamEvent] = []
    for choice in chunk.choices ?? [] {
      if let text = choice.delta?.content, !text.isEmpty { events.append(.text(text)) }
      if let reason = choice.finishReason { stopReason = NanoStopReason(openAI: reason) }
    }
    return events
  }

  mutating func end() throws -> [NanoStreamEvent] {
    // A stream that gave its finish reason but lost `[DONE]` is still a complete answer.
    stopReason == nil ? [] : finish()
  }

  private mutating func finish() -> [NanoStreamEvent] {
    guard !finished else { return [] }
    finished = true
    return [.finished(stopReason ?? .endTurn, usage.isEmpty ? nil : usage)]
  }

  private struct Chunk: Decodable {
    var choices: [Choice]?
    var usage: Usage?
    var error: NanoAPIErrorDetail?

    struct Choice: Decodable {
      var delta: Delta?
      var finishReason: String?

      enum CodingKeys: String, CodingKey {
        case delta
        case finishReason = "finish_reason"
      }
    }

    struct Delta: Decodable {
      var content: String?
    }

    struct Usage: Decodable {
      var promptTokens: Int?
      var completionTokens: Int?
      var promptTokensDetails: Details?

      struct Details: Decodable {
        var cachedTokens: Int?

        enum CodingKeys: String, CodingKey {
          case cachedTokens = "cached_tokens"
        }
      }

      enum CodingKeys: String, CodingKey {
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
        case promptTokensDetails = "prompt_tokens_details"
      }

      var value: NanoUsage {
        NanoUsage(
          inputTokens: promptTokens, outputTokens: completionTokens,
          cacheReadTokens: promptTokensDetails?.cachedTokens)
      }
    }
  }
}
