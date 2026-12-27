import Foundation
import Testing

@testable import NanoChat


@Suite("OpenAI-compatible client")
struct OpenAICompatibleClientTests {
  static let provider = NanoProvider(id: "p1", name: "OpenAI", kind: .openAICompatible)
  let key = TestSupport.key

  private func client(
    _ transport: FixtureTransport, provider: NanoProvider = Self.provider
  ) -> OpenAICompatibleClient {
    OpenAICompatibleClient(provider: provider, transport: transport)
  }

  // MARK: Streaming

  @Test func streamsTextThenFinishes() async throws {
    let transport = FixtureTransport(.ok(Fixtures.openAIHello))
    let events = try await TestSupport.events(
      client(transport).stream(TestSupport.conversation(), apiKey: key))
    #expect(
      events == [
        .text("Hello"), .text(", world"),
        .finished(.endTurn, NanoUsage(inputTokens: 9, outputTokens: 3)),
      ])
  }

  @Test func theLengthFinishReasonIsMaxTokens() async throws {
    let lines = [
      #"data: {"choices":[{"delta":{"content":"Long"},"finish_reason":null}]}"#,
      #"data: {"choices":[{"delta":{},"finish_reason":"length"}]}"#,
      "data: [DONE]",
    ]
    let events = try await TestSupport.events(
      client(FixtureTransport(.ok(lines))).stream(TestSupport.conversation(), apiKey: key))
    #expect(events == [.text("Long"), .finished(.maxTokens, nil)])
  }

  @Test func aNullContentIsSkipped() async throws {
    let lines = [
      #"data: {"choices":[{"delta":{"content":null},"finish_reason":null}]}"#,
      #"data: {"choices":[{"delta":{"content":"x"},"finish_reason":"stop"}]}"#,
      "data:[DONE]",
    ]
    let events = try await TestSupport.events(
      client(FixtureTransport(.ok(lines))).stream(TestSupport.conversation(), apiKey: key))
    #expect(events == [.text("x"), .finished(.endTurn, nil)])
  }

  @Test func aStreamThatLostDoneStillFinishes() async {
    let lines = [
      #"data: {"choices":[{"delta":{"content":"Hi"},"finish_reason":null}]}"#,
      #"data: {"choices":[{"delta":{},"finish_reason":"stop"}]}"#,
    ]
    let answer = await NanoAnswer.collect(
      client(FixtureTransport(.ok(lines))).stream(TestSupport.conversation(), apiKey: key))
    #expect(answer.text == "Hi")
    #expect(answer.cutOff == false)
  }

  // MARK: The request

  @Test func theRequestCarriesTheHeadersAndBody() async throws {
    let transport = FixtureTransport(.ok(Fixtures.openAIHello))
    let conversation = TestSupport.conversation(
      model: "gpt-test", system: "Be brief.",
      messages: [.user("One"), NanoMessage(role: .assistant, text: "Two"), .user("Three")])
    _ = await NanoAnswer.collect(client(transport).stream(conversation, apiKey: key))
    let requests = await transport.requests
    let request = try #require(requests.first)
    #expect(request.url?.absoluteString == "https://api.openai.com/v1/chat/completions")
    #expect(request.httpMethod == "POST")
    #expect(request.value(forHTTPHeaderField: "authorization") == "Bearer \(key)")

    let body = try TestSupport.body(of: request)
    let model = body["model"] as? String
    let stream = body["stream"] as? Bool
    #expect(model == "gpt-test")
    #expect(stream == true)
    #expect(body["max_tokens"] == nil)
    let streamOptions = body["stream_options"] as? [String: Any]
    #expect(streamOptions?["include_usage"] as? Bool == true)
    let messages = try #require(body["messages"] as? [[String: Any]])
    #expect(messages.compactMap { $0["role"] as? String } == ["system", "user", "assistant", "user"])
    #expect(messages.compactMap { $0["content"] as? String } == ["Be brief.", "One", "Two", "Three"])
  }

  @Test func aMessageWithContextIsOneStringWithABlankLineBeforeTheBlock() async throws {
    let transport = FixtureTransport(.ok(Fixtures.openAIHello))
    let now = "[now: 2026-11-23 19:48:19+08:00 (Mon)]"
    let conversation = TestSupport.conversation(
      messages: [.user("One", context: now), NanoMessage(role: .assistant, text: "Two"), .user("Three")])
    _ = await NanoAnswer.collect(client(transport).stream(conversation, apiKey: key))
    let requests = await transport.requests
    let body = try TestSupport.body(of: try #require(requests.first))
    let messages = try #require(body["messages"] as? [[String: Any]])
    #expect(
      messages.compactMap { $0["content"] as? String }
        == ["One\n\n<turn-context>\n\(now)\n</turn-context>", "Two", "Three"])
  }

  @Test func aTokenLimitIsSentWhenAsked() async throws {
    let transport = FixtureTransport(.ok(Fixtures.openAIHello))
    _ = await NanoAnswer.collect(
      client(transport).stream(
        TestSupport.conversation(), apiKey: key, options: NanoOptions(maxTokens: 100)))
    let requests = await transport.requests
    let body = try TestSupport.body(of: try #require(requests.first))
    let maxTokens = body["max_tokens"] as? Int
    #expect(maxTokens == 100)
  }

  @Test func aLocalServerTakesNoKeyAndItsOwnBaseURL() async throws {
    let local = NanoProvider(
      id: "local", name: "Local", kind: .openAICompatible,
      baseURL: URL(string: "http://localhost:11434")!, requiresKey: false)
    let transport = FixtureTransport(.ok(Fixtures.openAIHello))
    let answer = await NanoAnswer.collect(
      client(transport, provider: local).stream(TestSupport.conversation(), apiKey: nil))
    #expect(answer.text == "Hello, world")
    let requests = await transport.requests
    let request = try #require(requests.first)
    #expect(request.url?.absoluteString == "http://localhost:11434/v1/chat/completions")
    #expect(request.value(forHTTPHeaderField: "authorization") == nil)
  }

  @Test func aBaseURLWithAVersionIsNotGivenAnother() async throws {
    let router = NanoProvider(
      id: "or", name: "OpenRouter", kind: .openAICompatible,
      baseURL: URL(string: "https://openrouter.ai/api/v1/")!)
    let transport = FixtureTransport(.ok(Fixtures.openAIHello))
    _ = await NanoAnswer.collect(
      client(transport, provider: router).stream(TestSupport.conversation(), apiKey: key))
    let requests = await transport.requests
    let request = try #require(requests.first)
    #expect(request.url?.absoluteString == "https://openrouter.ai/api/v1/chat/completions")
  }

  // MARK: Failing

  @Test func noKeyFailsBeforeAnythingIsSent() async {
    let transport = FixtureTransport(.ok(Fixtures.openAIHello))
    let error = await TestSupport.failure(client(transport).stream(TestSupport.conversation(), apiKey: nil))
    #expect(error == .noKey)
    let requests = await transport.requests
    #expect(requests.isEmpty)
  }

  @Test(arguments: [401, 403])
  func aRefusedKeyIsSaidSoWithoutTheProvidersMessage(_ status: Int) async {
    // OpenAI echoes a masked copy of the key; the error must not carry it.
    let body = #"{"error":{"message":"Incorrect API key provided: sk-tes***123.","type":"invalid_request_error","code":"invalid_api_key"}}"#
    let transport = FixtureTransport(.refused(status, body))
    let error = await TestSupport.failure(client(transport).stream(TestSupport.conversation(), apiKey: key))
    #expect(error == .keyRefused)
    #expect(!(error?.userMessage.contains("sk-tes") ?? true))
  }

  @Test func aRateLimitIs429() async {
    let body = #"{"error":{"message":"Rate limit reached","type":"requests","code":"rate_limit_exceeded"}}"#
    let transport = FixtureTransport(.refused(429, body, headers: ["retry-after": "3"]))
    let error = await TestSupport.failure(client(transport).stream(TestSupport.conversation(), apiKey: key))
    #expect(error == .rateLimited(retryAfter: 3))
  }

  @Test func aTooLongConversationIsRecognised() async {
    let body = #"{"error":{"message":"This model's maximum context length is 8192 tokens. However, your messages resulted in 9000 tokens.","type":"invalid_request_error","param":"messages","code":"context_length_exceeded"}}"#
    let transport = FixtureTransport(.refused(400, body))
    let error = await TestSupport.failure(client(transport).stream(TestSupport.conversation(), apiKey: key))
    #expect(error == .contextTooLong)
  }

  @Test func aTooLongConversationIsRecognisedByAServerThatOnlyWordsIt() async {
    let body = #"{"error":"the request exceeds the available context window"}"#
    let transport = FixtureTransport(.refused(400, body))
    let error = await TestSupport.failure(client(transport).stream(TestSupport.conversation(), apiKey: key))
    #expect(error == .contextTooLong)
  }

  @Test func anotherFailureKeepsTheProvidersMessage() async {
    let body = #"{"error":{"message":"The model `nope` does not exist","type":"invalid_request_error","code":"model_not_found"}}"#
    let transport = FixtureTransport(.refused(404, body))
    let error = await TestSupport.failure(client(transport).stream(TestSupport.conversation(), apiKey: key))
    #expect(error == .other(status: 404, message: "The model `nope` does not exist"))
  }

  // MARK: Cut off

  @Test func anErrorChunkMidStreamKeepsTheTextAndMarksItCutOff() async {
    let lines = [
      #"data: {"choices":[{"delta":{"content":"Hel"},"finish_reason":null}]}"#,
      #"data: {"error":{"message":"Provider disconnected","code":502}}"#,
    ]
    let answer = await NanoAnswer.collect(
      client(FixtureTransport(.ok(lines))).stream(TestSupport.conversation(), apiKey: key))
    #expect(answer.text == "Hel")
    #expect(answer.cutOff)
    #expect(answer.error == .other(status: nil, message: "Provider disconnected"))
  }

  @Test func aBrokenConnectionKeepsTheTextAndMarksItCutOff() async {
    let lines = [#"data: {"choices":[{"delta":{"content":"Hel"},"finish_reason":null}]}"#]
    let answer = await NanoAnswer.collect(
      client(FixtureTransport(.breaking(lines))).stream(TestSupport.conversation(), apiKey: key))
    #expect(answer.text == "Hel")
    #expect(answer.cutOff)
    #expect(answer.error?.isNetwork == true)
  }

  @Test func aStreamThatEndsWithoutAnEndIsCutOff() async {
    let lines = [#"data: {"choices":[{"delta":{"content":"Hel"},"finish_reason":null}]}"#]
    let answer = await NanoAnswer.collect(
      client(FixtureTransport(.ok(lines))).stream(TestSupport.conversation(), apiKey: key))
    #expect(answer.text == "Hel")
    #expect(answer.cutOff)
    #expect(answer.error?.isNetwork == true)
  }

  // MARK: Models

  @Test func listsModelsSortedById() async throws {
    let body =
      #"{"object":"list","data":[{"id":"gpt-b","object":"model","created":1700000000,"owned_by":"openai"},{"id":"gpt-a","object":"model","created":1690000000,"owned_by":"openai"},{"id":"vendor/named","name":"A Named Model","object":"model"}]}"#
    let transport = FixtureTransport(.ok([body]))
    let models = try await client(transport).models(apiKey: key)
    #expect(models.map(\.id) == ["gpt-a", "gpt-b", "vendor/named"])
    #expect(models[1].created == Date(timeIntervalSince1970: 1_700_000_000))
    #expect(models[2].displayName == "A Named Model")
    #expect(models[2].created == nil)
    let requests = await transport.requests
    let request = try #require(requests.first)
    #expect(request.url?.absoluteString == "https://api.openai.com/v1/models")
    #expect(request.httpMethod == "GET")
    #expect(request.value(forHTTPHeaderField: "authorization") == "Bearer \(key)")
  }

  @Test func theModelsListFailsInPlainCategories() async {
    let refused = FixtureTransport(.refused(401, #"{"error":{"message":"Incorrect API key","code":"invalid_api_key"}}"#))
    do {
      _ = try await client(refused).models(apiKey: key)
      Issue.record("expected a refusal")
    } catch {
      #expect(error as? NanoError == .keyRefused)
    }
    do {
      _ = try await client(FixtureTransport()).models(apiKey: nil)
      Issue.record("expected noKey")
    } catch {
      #expect(error as? NanoError == .noKey)
    }
  }

  @Test func theFactoryMakesTheClientOfTheKind() {
    let transport = FixtureTransport()
    #expect(NanoClients.make(for: AnthropicClientTests.provider, transport: transport) is AnthropicClient)
    #expect(NanoClients.make(for: Self.provider, transport: transport) is OpenAICompatibleClient)
  }
}
