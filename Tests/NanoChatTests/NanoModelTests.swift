import Foundation
import Testing

@testable import NanoChat


@Suite("Nano providers, conversations and errors")
struct NanoModelTests {
  // MARK: Providers

  @Test func aNewProviderStartsWithItsKindsBaseURL() {
    let anthropic = NanoProvider(name: "A", kind: .anthropic)
    let openAI = NanoProvider(name: "O", kind: .openAICompatible)
    #expect(anthropic.baseURL.absoluteString == "https://api.anthropic.com")
    #expect(openAI.baseURL.absoluteString == "https://api.openai.com/v1")
    #expect(anthropic.requiresKey)
  }

  @Test(
    arguments: [
      ("https://api.anthropic.com", "https://api.anthropic.com/v1/messages"),
      ("https://api.anthropic.com/", "https://api.anthropic.com/v1/messages"),
      ("https://api.anthropic.com/v1", "https://api.anthropic.com/v1/messages"),
      ("https://example.com/proxy", "https://example.com/proxy/v1/messages"),
      ("https://openrouter.ai/api/v1", "https://openrouter.ai/api/v1/messages"),
      ("http://localhost:11434", "http://localhost:11434/v1/messages"),
      ("https://example.com/v2/", "https://example.com/v2/messages"),
      ("https://example.com/video", "https://example.com/video/v1/messages"),
    ])
  func theEndpointAddsAVersionOnlyWhenThereIsNone(base: String, expected: String) {
    let provider = NanoProvider(
      name: "P", kind: .anthropic, baseURL: URL(string: base)!)
    #expect(provider.endpoint("messages").absoluteString == expected)
  }

  @Test func aProviderRoundTripsAndHoldsNoKey() throws {
    let provider = NanoProvider(
      id: "p1", name: "Local", kind: .openAICompatible,
      baseURL: URL(string: "http://localhost:1234/v1")!, defaultModel: "qwen", requiresKey: false)
    let data = try JSONEncoder().encode(provider)
    #expect(try JSONDecoder().decode(NanoProvider.self, from: data) == provider)
    let text = String(decoding: data, as: UTF8.self).lowercased()
    #expect(!text.contains("apikey"))
    #expect(!text.contains("secret"))
  }

  // MARK: Conversations

  @Test func theTitleIsTheFirstMessageTrimmedToALine() {
    var conversation = NanoConversation(providerID: "p", model: "m")
    #expect(conversation.title == "New chat")
    conversation.messages = [.user("  \n  How do I   reset\ta router?\nSecond line  ")]
    #expect(conversation.title == "How do I reset a router?")
  }

  @Test func aLongTitleIsCutWithAnEllipsis() {
    let conversation = NanoConversation(
      providerID: "p", model: "m",
      messages: [.user(String(repeating: "word ", count: 40))])
    #expect(conversation.title.count == NanoConversation.titleLimit)
    #expect(conversation.title.hasSuffix("…"))
    #expect(!conversation.title.contains("\n"))
  }

  @Test func lastActivityIsTheLastMessagesTimeOrTheCreation() {
    let created = Date(timeIntervalSince1970: 1_700_000_000)
    let later = Date(timeIntervalSince1970: 1_700_000_500)
    var conversation = NanoConversation(providerID: "p", model: "m", created: created)
    #expect(conversation.lastActivity == created)
    conversation.messages.append(.user("Hi", created: later))
    #expect(conversation.lastActivity == later)
  }

  // MARK: Stop reasons and usage

  @Test func stopReasonsAreOneVocabulary() {
    #expect(NanoStopReason(anthropic: "end_turn") == .endTurn)
    #expect(NanoStopReason(anthropic: "stop_sequence") == .endTurn)
    #expect(NanoStopReason(anthropic: "max_tokens") == .maxTokens)
    #expect(NanoStopReason(anthropic: "refusal") == .refusal)
    #expect(NanoStopReason(anthropic: "tool_use") == .other)
    #expect(NanoStopReason(openAI: "stop") == .endTurn)
    #expect(NanoStopReason(openAI: "length") == .maxTokens)
    #expect(NanoStopReason(openAI: "content_filter") == .refusal)
    #expect(NanoStopReason(openAI: nil) == .other)
  }

  @Test func usageMergesWithTheLaterCountsWinning() {
    let start = NanoUsage(inputTokens: 25, outputTokens: 1, cacheReadTokens: 10)
    let delta = NanoUsage(outputTokens: 15)
    #expect(
      start.merged(with: delta)
        == NanoUsage(inputTokens: 25, outputTokens: 15, cacheReadTokens: 10))
    #expect(NanoUsage().isEmpty)
    #expect(!start.isEmpty)
  }

  // MARK: Errors

  @Test func everyErrorHasAPlainSentence() {
    let errors: [NanoError] = [
      .noKey, .keyRefused, .rateLimited(retryAfter: nil), .rateLimited(retryAfter: 30),
      .contextTooLong, .network("offline"), .other(status: 500, message: "Server trouble"),
    ]
    for error in errors {
      #expect(!error.userMessage.isEmpty)
      #expect(error.errorDescription == error.userMessage)
      #expect(error.description == error.userMessage)
    }
    #expect(NanoError.rateLimited(retryAfter: 30).userMessage.contains("30"))
    #expect(NanoError.other(status: 500, message: "Server trouble").userMessage == "Server trouble")
  }

  @Test func theKeyIsScrubbedFromWhatAnErrorCarries() {
    let secret = TestSupport.key
    let network = NanoErrorMapper.wrap(NanoError.network("failed for \(secret)"), secret: secret)
    #expect(network == .network("failed for [key]"))
    let other = NanoErrorMapper.wrap(
      NanoError.other(status: 400, message: "bad \(secret) bad"), secret: secret)
    #expect(other == .other(status: 400, message: "bad [key] bad"))
    let foreign = NanoErrorMapper.wrap(
      NSError(domain: "x", code: 1, userInfo: [NSLocalizedDescriptionKey: "oops \(secret)"]),
      secret: secret)
    #expect(foreign == .network("oops [key]"))
    #expect(NanoErrorMapper.scrub("no key here", secret: nil) == "no key here")
    #expect(NanoErrorMapper.scrub("no key here", secret: "") == "no key here")
  }

  @Test func errorBodiesInEitherShapeAreRead() {
    let anthropic = NanoErrorMapper.detail(
      inBody: #"{"type":"error","error":{"type":"api_error","message":"Internal"}}"#)
    #expect(anthropic == NanoAPIErrorDetail(type: "api_error", message: "Internal"))
    let openAI = NanoErrorMapper.detail(
      inBody: #"{"error":{"message":"No","type":"invalid_request_error","code":"model_not_found"}}"#)
    #expect(
      openAI
        == NanoAPIErrorDetail(type: "invalid_request_error", message: "No", code: "model_not_found"))
    let numeric = NanoErrorMapper.detail(inBody: #"{"error":{"message":"Gone","code":502}}"#)
    #expect(numeric?.code == "502")
    let plain = NanoErrorMapper.detail(inBody: #"{"error":"Just text"}"#)
    #expect(plain?.message == "Just text")
    let topLevel = NanoErrorMapper.detail(inBody: #"{"message":"Top"}"#)
    #expect(topLevel?.message == "Top")
    #expect(NanoErrorMapper.detail(inBody: "<html>") == nil)
  }

  @Test func eachKindRecognisesATooLongConversationInItsOwnWords() {
    func tooLong(_ kind: NanoProviderKind, _ status: Int?, _ detail: NanoAPIErrorDetail) -> Bool {
      NanoErrorMapper.isContextTooLong(kind: kind, status: status, detail: detail)
    }
    #expect(tooLong(.anthropic, 400, NanoAPIErrorDetail(type: "invalid_request_error", message: "prompt is too long: 9 tokens > 8 maximum")))
    #expect(tooLong(.anthropic, 413, NanoAPIErrorDetail(type: "request_too_large", message: "Request exceeds the maximum size")))
    #expect(tooLong(.openAICompatible, 400, NanoAPIErrorDetail(message: "x", code: "context_length_exceeded")))
    #expect(tooLong(.openAICompatible, 400, NanoAPIErrorDetail(message: "This model's maximum context length is 8192 tokens")))
    #expect(tooLong(.openAICompatible, nil, NanoAPIErrorDetail(message: "Reduce the length of the messages")))
    #expect(!tooLong(.openAICompatible, 400, NanoAPIErrorDetail(message: "model not found")))
    #expect(!tooLong(.anthropic, 500, NanoAPIErrorDetail(message: "prompt is too long")))
  }

  @Test func theTransportLowercasesHeaderNames() throws {
    let response = try #require(
      HTTPURLResponse(
        url: URL(string: "https://example.com")!, statusCode: 429, httpVersion: "HTTP/1.1",
        headerFields: ["Retry-After": "9", "Content-Type": "application/json"]))
    let headers = NanoHTTP.headers(of: response)
    #expect(headers["retry-after"] == "9")
    #expect(headers["content-type"] == "application/json")
    #expect(NanoHTTP.headers(of: nil).isEmpty)
  }

  // MARK: Answers

  @Test func anAnswerBecomesAnAssistantMessage() {
    var answer = NanoAnswer()
    answer.text = "Hello"
    answer.stopReason = .endTurn
    answer.usage = NanoUsage(inputTokens: 1, outputTokens: 2)
    let message = answer.message(created: Date(timeIntervalSince1970: 1_700_000_000))
    #expect(message.role == .assistant)
    #expect(message.text == "Hello")
    #expect(message.stopReason == .endTurn)
    #expect(message.usage == answer.usage)
    #expect(!message.cutOff)
    #expect(!answer.isEmpty)
  }

  @Test func aStreamThatEndsAtOnceIsAnEmptyCutOffAnswer() async {
    let (stream, continuation) = AsyncThrowingStream<NanoStreamEvent, Error>.makeStream()
    continuation.finish()
    let answer = await NanoAnswer.collect(stream)
    #expect(answer.isEmpty)
    #expect(answer.cutOff)
    #expect(answer.error == nil)
  }

  @Test func collectCallsBackWithEachPiece() async {
    let (stream, continuation) = AsyncThrowingStream<NanoStreamEvent, Error>.makeStream()
    continuation.yield(.text("a"))
    continuation.yield(.text("b"))
    continuation.yield(.finished(.endTurn, nil))
    continuation.finish()
    let pieces = PieceLog()
    let answer = await NanoAnswer.collect(stream, onText: { pieces.add($0) })
    #expect(answer.text == "ab")
    #expect(pieces.all == ["a", "b"])
  }
}


/// Collects what a `@Sendable` callback is given.
private final class PieceLog: @unchecked Sendable {
  private let lock = NSLock()
  private var pieces: [String] = []

  func add(_ piece: String) {
    lock.lock()
    pieces.append(piece)
    lock.unlock()
  }

  var all: [String] {
    lock.lock()
    defer { lock.unlock() }
    return pieces
  }
}
