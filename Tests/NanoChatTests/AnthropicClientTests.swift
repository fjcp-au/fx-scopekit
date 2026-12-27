import Foundation
import Testing

@testable import NanoChat


@Suite("Anthropic client")
struct AnthropicClientTests {
  static let provider = NanoProvider(id: "p1", name: "Anthropic", kind: .anthropic)
  let key = TestSupport.key

  private func client(_ transport: FixtureTransport) -> AnthropicClient {
    AnthropicClient(provider: Self.provider, transport: transport)
  }

  // MARK: Streaming

  @Test func streamsTextThenFinishes() async throws {
    let transport = FixtureTransport(.ok(Fixtures.anthropicHello))
    let events = try await TestSupport.events(
      client(transport).stream(TestSupport.conversation(), apiKey: key))
    #expect(
      events == [
        .text("Hello"), .text(", world"),
        .finished(.endTurn, NanoUsage(inputTokens: 25, outputTokens: 15)),
      ])
  }

  @Test func collectsAnAnswer() async {
    let transport = FixtureTransport(.ok(Fixtures.anthropicHello))
    let answer = await NanoAnswer.collect(
      client(transport).stream(TestSupport.conversation(), apiKey: key))
    #expect(answer.text == "Hello, world")
    #expect(answer.stopReason == .endTurn)
    #expect(answer.cutOff == false)
    #expect(answer.error == nil)
    #expect(answer.message().role == .assistant)
  }

  @Test func theMaxTokensStopReasonIsReported() async throws {
    let lines = [
      #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Long"}}"#,
      #"data: {"type":"message_delta","delta":{"stop_reason":"max_tokens"},"usage":{"output_tokens":4096}}"#,
      #"data: {"type":"message_stop"}"#,
    ]
    let events = try await TestSupport.events(
      client(FixtureTransport(.ok(lines))).stream(TestSupport.conversation(), apiKey: key))
    #expect(events.last == .finished(.maxTokens, NanoUsage(outputTokens: 4096)))
  }

  @Test func aStreamThatLostMessageStopStillFinishes() async throws {
    let lines = [
      #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hi"}}"#,
      #"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":2}}"#,
    ]
    let answer = await NanoAnswer.collect(
      client(FixtureTransport(.ok(lines))).stream(TestSupport.conversation(), apiKey: key))
    #expect(answer.text == "Hi")
    #expect(answer.cutOff == false)
  }

  // MARK: The request

  @Test func theRequestCarriesTheHeadersAndBody() async throws {
    let transport = FixtureTransport(.ok(Fixtures.anthropicHello))
    let conversation = TestSupport.conversation(
      model: "claude-test", system: "Be brief.",
      messages: [
        .user("One"), NanoMessage(role: .assistant, text: "Two"), .user("Three"),
      ])
    _ = await NanoAnswer.collect(client(transport).stream(conversation, apiKey: "  \(key)\n"))
    let requests = await transport.requests
    let request = try #require(requests.first)
    #expect(request.url?.absoluteString == "https://api.anthropic.com/v1/messages")
    #expect(request.httpMethod == "POST")
    #expect(request.value(forHTTPHeaderField: "x-api-key") == key)
    #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
    #expect(request.value(forHTTPHeaderField: "content-type") == "application/json")

    let body = try TestSupport.body(of: request)
    let model = body["model"] as? String
    let maxTokens = body["max_tokens"] as? Int
    let stream = body["stream"] as? Bool
    let system = body["system"] as? String
    #expect(model == "claude-test")
    #expect(maxTokens == 4096)
    #expect(stream == true)
    #expect(system == "Be brief.")

    let messages = try #require(body["messages"] as? [[String: Any]])
    #expect(messages.compactMap { $0["role"] as? String } == ["user", "assistant", "user"])
    let blocks = try messages.map { message in
      try #require(message["content"] as? [[String: Any]])
    }
    let texts = blocks.compactMap { $0.first?["text"] as? String }
    #expect(texts == ["One", "Two", "Three"])
    // One cache breakpoint, on the last message only.
    let marked = blocks.map { $0.first?["cache_control"] != nil }
    #expect(marked == [false, false, true])
    let control = blocks.last?.first?["cache_control"] as? [String: Any]
    #expect(control?["type"] as? String == "ephemeral")
  }

  @Test func aMessageWithContextGetsASecondBlockAndTheBreakpointMovesToIt() async throws {
    let transport = FixtureTransport(.ok(Fixtures.anthropicHello))
    let now = "[now: 2026-11-23 19:48:19+08:00 (Mon)]"
    let conversation = TestSupport.conversation(
      messages: [
        .user("One", context: now), NanoMessage(role: .assistant, text: "Two"),
        .user("Three", context: "[now: 2026-11-23 19:50:00+08:00 (Mon)]"),
      ])
    _ = await NanoAnswer.collect(client(transport).stream(conversation, apiKey: key))
    let requests = await transport.requests
    let body = try TestSupport.body(of: try #require(requests.first))
    let messages = try #require(body["messages"] as? [[String: Any]])
    let blocks = try messages.map { try #require($0["content"] as? [[String: Any]]) }
    #expect(blocks.map(\.count) == [2, 1, 2])
    #expect(blocks[0].compactMap { $0["text"] as? String } == ["One", "\n<turn-context>\n\(now)\n</turn-context>"])
    #expect(blocks[1].compactMap { $0["text"] as? String } == ["Two"])
    // One breakpoint, on the last block of the last message.
    let marked = blocks.map { $0.map { $0["cache_control"] != nil } }
    #expect(marked == [[false, false], [false], [false, true]])
  }

  @Test func aMessageWithNoContextIsOneBlock() async throws {
    let transport = FixtureTransport(.ok(Fixtures.anthropicHello))
    let conversation = TestSupport.conversation(messages: [.user("One", context: ""), .user("Two")])
    _ = await NanoAnswer.collect(client(transport).stream(conversation, apiKey: key))
    let requests = await transport.requests
    let body = try TestSupport.body(of: try #require(requests.first))
    let messages = try #require(body["messages"] as? [[String: Any]])
    let counts = try messages.map { try #require($0["content"] as? [[String: Any]]).count }
    #expect(counts == [1, 1])
  }

  @Test func theTokenLimitCanBeRaisedAndTheSystemPromptLeftOut() async throws {
    let transport = FixtureTransport(.ok(Fixtures.anthropicHello))
    _ = await NanoAnswer.collect(
      client(transport).stream(
        TestSupport.conversation(), apiKey: key, options: NanoOptions(maxTokens: 9000)))
    let requests = await transport.requests
    let body = try TestSupport.body(of: try #require(requests.first))
    let maxTokens = body["max_tokens"] as? Int
    #expect(maxTokens == 9000)
    #expect(body["system"] == nil)
  }

  @Test func anEmptyMessageIsNotSent() async throws {
    let transport = FixtureTransport(.ok(Fixtures.anthropicHello))
    let conversation = TestSupport.conversation(
      messages: [
        .user("One"), NanoMessage(role: .assistant, text: "", cutOff: true), .user("Two"),
      ])
    _ = await NanoAnswer.collect(client(transport).stream(conversation, apiKey: key))
    let requests = await transport.requests
    let body = try TestSupport.body(of: try #require(requests.first))
    let messages = try #require(body["messages"] as? [[String: Any]])
    #expect(messages.count == 2)
  }

  @Test func aModelIdTypedInNeedNotBeInTheList() async throws {
    let transport = FixtureTransport(.ok(Fixtures.anthropicHello))
    let conversation = TestSupport.conversation(model: "my-private-model-9")
    let answer = await NanoAnswer.collect(client(transport).stream(conversation, apiKey: key))
    #expect(answer.text == "Hello, world")
    let requests = await transport.requests
    let body = try TestSupport.body(of: try #require(requests.first))
    let model = body["model"] as? String
    #expect(model == "my-private-model-9")
  }

  // MARK: Failing

  @Test(arguments: [nil, "", "   "] as [String?])
  func noKeyFailsBeforeAnythingIsSent(_ apiKey: String?) async {
    let transport = FixtureTransport(.ok(Fixtures.anthropicHello))
    let error = await TestSupport.failure(client(transport).stream(TestSupport.conversation(), apiKey: apiKey))
    #expect(error == .noKey)
    let requests = await transport.requests
    #expect(requests.isEmpty)
  }

  @Test(arguments: [401, 403])
  func aRefusedKeyIsSaidSo(_ status: Int) async {
    let body = #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#
    let transport = FixtureTransport(.refused(status, body))
    let error = await TestSupport.failure(client(transport).stream(TestSupport.conversation(), apiKey: key))
    #expect(error == .keyRefused)
  }

  @Test func aRateLimitCarriesTheRetryAfter() async {
    let body = #"{"type":"error","error":{"type":"rate_limit_error","message":"Number of requests has exceeded"}}"#
    let transport = FixtureTransport(.refused(429, body, headers: ["retry-after": "12"]))
    let error = await TestSupport.failure(client(transport).stream(TestSupport.conversation(), apiKey: key))
    #expect(error == .rateLimited(retryAfter: 12))
  }

  @Test func aMixedCaseRetryAfterIsFound() async {
    let body = #"{"type":"error","error":{"type":"rate_limit_error","message":"Slow down"}}"#
    let transport = FixtureTransport(.refused(429, body, headers: ["Retry-After": " 7 "]))
    let error = await TestSupport.failure(client(transport).stream(TestSupport.conversation(), apiKey: key))
    #expect(error == .rateLimited(retryAfter: 7))
  }

  @Test func overloadedIs529() async {
    let body = #"{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#
    let transport = FixtureTransport(.refused(529, body))
    let error = await TestSupport.failure(client(transport).stream(TestSupport.conversation(), apiKey: key))
    #expect(error == .rateLimited(retryAfter: nil))
  }

  @Test func aTooLongPromptIsRecognised() async {
    let body = #"{"type":"error","error":{"type":"invalid_request_error","message":"prompt is too long: 250000 tokens > 200000 maximum"}}"#
    let transport = FixtureTransport(.refused(400, body))
    let error = await TestSupport.failure(client(transport).stream(TestSupport.conversation(), apiKey: key))
    #expect(error == .contextTooLong)
  }

  @Test func anotherBadRequestKeepsTheProvidersMessage() async {
    let body = #"{"type":"error","error":{"type":"invalid_request_error","message":"model: not found"}}"#
    let transport = FixtureTransport(.refused(400, body))
    let error = await TestSupport.failure(client(transport).stream(TestSupport.conversation(), apiKey: key))
    #expect(error == .other(status: 400, message: "model: not found"))
  }

  @Test func aBodyThatIsNotJSONIsStillReported() async {
    let transport = FixtureTransport(.refused(502, "Bad gateway"))
    let error = await TestSupport.failure(client(transport).stream(TestSupport.conversation(), apiKey: key))
    #expect(error == .other(status: 502, message: "Bad gateway"))
  }

  @Test func aConnectionFailureBeforeTheStreamIsANetworkError() async {
    var reply = FixtureTransport.Reply()
    reply.openFailure = URLError(.notConnectedToInternet)
    let transport = FixtureTransport(reply)
    let error = await TestSupport.failure(client(transport).stream(TestSupport.conversation(), apiKey: key))
    #expect(error?.isNetwork == true)
  }

  // MARK: Cut off

  @Test func anErrorMidStreamKeepsTheTextAndMarksItCutOff() async {
    let transport = FixtureTransport(.ok(Fixtures.anthropicOverloadedMidStream))
    let answer = await NanoAnswer.collect(
      client(transport).stream(TestSupport.conversation(), apiKey: key))
    #expect(answer.text == "Hel")
    #expect(answer.cutOff)
    #expect(answer.error == .rateLimited(retryAfter: nil))
    #expect(answer.message().cutOff)
  }

  @Test func aBrokenConnectionKeepsTheTextAndMarksItCutOff() async {
    let transport = FixtureTransport(.breaking(Fixtures.anthropicPartial))
    let answer = await NanoAnswer.collect(
      client(transport).stream(TestSupport.conversation(), apiKey: key))
    #expect(answer.text == "Hello, wor")
    #expect(answer.cutOff)
    #expect(answer.error?.isNetwork == true)
  }

  @Test func aStreamThatEndsWithoutAnEndIsCutOff() async {
    let transport = FixtureTransport(.ok(Fixtures.anthropicPartial))
    let answer = await NanoAnswer.collect(
      client(transport).stream(TestSupport.conversation(), apiKey: key))
    #expect(answer.text == "Hello, wor")
    #expect(answer.cutOff)
    #expect(answer.error?.isNetwork == true)
  }

  @Test(.timeLimit(.minutes(1)))
  func cancellingKeepsWhatCameAndMarksItCutOff() async {
    let transport = FixtureTransport(.hanging(Fixtures.anthropicPartial))
    let (signal, signalContinuation) = AsyncStream<Void>.makeStream()
    let stream = client(transport).stream(TestSupport.conversation(), apiKey: key)
    let task = Task {
      await NanoAnswer.collect(stream, onText: { _ in signalContinuation.yield() })
    }
    for await _ in signal { break }
    task.cancel()
    let answer = await task.value
    #expect(!answer.text.isEmpty)
    #expect(answer.cutOff)
    #expect(answer.error == nil)
  }

  // MARK: The key stays out

  @Test func theKeyIsScrubbedFromAMessageTheProviderEchoes() async {
    let body = #"{"type":"error","error":{"type":"invalid_request_error","message":"bad request for \#(key)"}}"#
    let transport = FixtureTransport(.refused(400, body))
    let error = await TestSupport.failure(client(transport).stream(TestSupport.conversation(), apiKey: key))
    let text = error.map { "\($0) \($0.userMessage) \(String(reflecting: $0))" } ?? ""
    #expect(!text.isEmpty)
    #expect(!text.contains(key))
    #expect(error == .other(status: 400, message: "bad request for [key]"))
  }

  @Test func theKeyIsScrubbedFromAnErrorInTheStream() async {
    let lines = [
      #"data: {"type":"error","error":{"type":"api_error","message":"trouble with \#(key)"}}"#
    ]
    let transport = FixtureTransport(.ok(lines))
    let answer = await NanoAnswer.collect(
      client(transport).stream(TestSupport.conversation(), apiKey: key))
    let text = answer.error.map { "\($0) \(String(reflecting: $0))" } ?? ""
    #expect(!text.isEmpty)
    #expect(!text.contains(key))
  }

  // MARK: Models

  @Test func listsEveryPageOfModels() async throws {
    let first =
      #"{"data":[{"id":"claude-b","display_name":"Claude B","created_at":"2025-05-01T00:00:00Z","type":"model"},{"id":"claude-a","display_name":"Claude A","created_at":"2025-02-19T00:00:00Z","type":"model"}],"has_more":true,"first_id":"claude-b","last_id":"claude-a"}"#
    let second =
      #"{"data":[{"id":"claude-c","display_name":"Claude C","created_at":"2024-01-01T00:00:00Z","type":"model"}],"has_more":false,"first_id":"claude-c","last_id":"claude-c"}"#
    let transport = FixtureTransport(.ok([first]), .ok([second]))
    let models = try await client(transport).models(apiKey: key)
    #expect(models.map(\.id) == ["claude-b", "claude-a", "claude-c"])
    #expect(models[1].displayName == "Claude A")
    #expect(models[1].created == Date(timeIntervalSince1970: 1_739_923_200))

    let requests = await transport.requests
    #expect(requests.count == 2)
    let firstURL = requests[0].url?.absoluteString ?? ""
    let secondURL = requests[1].url?.absoluteString ?? ""
    #expect(firstURL.hasPrefix("https://api.anthropic.com/v1/models?"))
    #expect(firstURL.contains("limit=1000"))
    #expect(!firstURL.contains("after_id"))
    #expect(secondURL.contains("after_id=claude-a"))
    #expect(requests[0].value(forHTTPHeaderField: "x-api-key") == key)
    #expect(requests[0].value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
  }

  @Test func modelDatesParseWithAndWithoutFractionalSeconds() {
    let whole = Date(timeIntervalSince1970: 1_739_923_200)
    #expect(AnthropicClient.date("2025-02-19T00:00:00Z") == whole)
    #expect(AnthropicClient.date("2025-02-19T00:00:00.000Z") == whole)
    #expect(AnthropicClient.date("2025-02-19T11:00:00+11:00") == whole)
    #expect(AnthropicClient.date("2025-02-19T00:00:00.5Z") == whole.addingTimeInterval(0.5))
    #expect(AnthropicClient.date("yesterday") == nil)
    #expect(AnthropicClient.date("") == nil)
    #expect(AnthropicClient.date(nil) == nil)
  }

  @Test func theModelsListFailsInPlainCategories() async {
    let refused = FixtureTransport(.refused(401, #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#))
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

  @Test func aModelsListThatIsNotUnderstoodIsReported() async {
    let transport = FixtureTransport(.ok(["<html>nope</html>"]))
    do {
      _ = try await client(transport).models(apiKey: key)
      Issue.record("expected an error")
    } catch {
      #expect(error is NanoError)
    }
  }
}
