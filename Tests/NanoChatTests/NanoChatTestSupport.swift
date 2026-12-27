import Foundation
import Testing

@testable import NanoChat


/// A transport that answers from a script, and remembers what it was asked.
actor FixtureTransport: NanoTransport {
  struct Reply: Sendable {
    var status = 200
    var headers: [String: String] = [:]
    var lines: [String] = []
    /// Thrown from the body after the lines.
    var failure: (any Error)?
    /// Thrown from `open`, before any response.
    var openFailure: (any Error)?
    /// The body never ends: it yields its lines and waits.
    var holdOpen = false

    /// A 200 whose body is these lines.
    static func ok(_ lines: [String]) -> Reply { Reply(lines: lines) }

    /// A 200 whose body gives these lines, then breaks.
    static func breaking(_ lines: [String], with failure: any Error = URLError(.networkConnectionLost))
      -> Reply
    {
      Reply(lines: lines, failure: failure)
    }

    /// A 200 whose body gives these lines and then waits for ever.
    static func hanging(_ lines: [String]) -> Reply { Reply(lines: lines, holdOpen: true) }

    /// A refusal with a JSON body.
    static func refused(_ status: Int, _ body: String, headers: [String: String] = [:]) -> Reply {
      Reply(status: status, headers: headers, lines: body.components(separatedBy: "\n"))
    }
  }

  private var replies: [Reply]
  private var held: [AsyncThrowingStream<String, Error>.Continuation] = []
  private(set) var requests: [URLRequest] = []

  init(_ replies: Reply...) {
    self.replies = replies
  }

  func open(_ request: URLRequest) async throws -> NanoHTTPResponse {
    requests.append(request)
    guard !replies.isEmpty else { throw URLError(.cannotConnectToHost) }
    let reply = replies.removeFirst()
    if let failure = reply.openFailure { throw failure }
    let (lines, continuation) = AsyncThrowingStream<String, Error>.makeStream()
    for line in reply.lines { continuation.yield(line) }
    if reply.holdOpen {
      held.append(continuation)
    } else {
      continuation.finish(throwing: reply.failure)
    }
    return NanoHTTPResponse(status: reply.status, headers: reply.headers, lines: lines)
  }
}


extension NanoError {
  var isNetwork: Bool {
    switch self {
    case .network: return true
    default: return false
    }
  }
}


enum TestSupport {
  static let key = "sk-test-secret-123"

  static func conversation(
    model: String = "test-model", system: String? = nil, messages: [NanoMessage]? = nil
  ) -> NanoConversation {
    NanoConversation(
      id: "c1", providerID: "p1", model: model,
      created: Date(timeIntervalSince1970: 1_700_000_000), system: system,
      messages: messages ?? [.user("Hi", created: Date(timeIntervalSince1970: 1_700_000_001))])
  }

  /// The JSON object a request carries.
  static func body(of request: URLRequest) throws -> [String: Any] {
    let data = try #require(request.httpBody)
    return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
  }

  /// The events of a stream, or the error that ended it.
  static func events(_ stream: AsyncThrowingStream<NanoStreamEvent, Error>) async throws -> [NanoStreamEvent] {
    var events: [NanoStreamEvent] = []
    for try await event in stream { events.append(event) }
    return events
  }

  /// The error that ends a stream, nil when it ends well.
  static func failure(_ stream: AsyncThrowingStream<NanoStreamEvent, Error>) async -> NanoError? {
    do {
      for try await _ in stream {}
      return nil
    } catch {
      return error as? NanoError
    }
  }
}


/// Streams as the providers send them.
enum Fixtures {
  static let anthropicHello: [String] = [
    "event: message_start",
    #"data: {"type":"message_start","message":{"id":"msg_1","type":"message","role":"assistant","content":[],"model":"claude-test","stop_reason":null,"usage":{"input_tokens":25,"output_tokens":1}}}"#,
    "",
    "event: content_block_start",
    #"data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
    "",
    "event: ping",
    #"data: {"type": "ping"}"#,
    "",
    "event: content_block_delta",
    #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hello"}}"#,
    "",
    "event: content_block_delta",
    #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":", world"}}"#,
    "",
    "event: content_block_stop",
    #"data: {"type":"content_block_stop","index":0}"#,
    "",
    "event: message_delta",
    #"data: {"type":"message_delta","delta":{"stop_reason":"end_turn","stop_sequence":null},"usage":{"output_tokens":15}}"#,
    "",
    "event: message_stop",
    #"data: {"type":"message_stop"}"#,
    "",
  ]

  /// The start of an answer: two pieces and no end.
  static let anthropicPartial: [String] = [
    #"data: {"type":"message_start","message":{"usage":{"input_tokens":25,"output_tokens":1}}}"#,
    #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hel"}}"#,
    #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"lo, wor"}}"#,
  ]

  static let anthropicOverloadedMidStream: [String] = [
    #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hel"}}"#,
    #"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#,
  ]

  static let openAIHello: [String] = [
    #"data: {"id":"c1","object":"chat.completion.chunk","choices":[{"index":0,"delta":{"role":"assistant","content":""},"finish_reason":null}]}"#,
    "",
    #"data: {"id":"c1","object":"chat.completion.chunk","choices":[{"index":0,"delta":{"content":"Hello"},"finish_reason":null}]}"#,
    "",
    #"data: {"id":"c1","object":"chat.completion.chunk","choices":[{"index":0,"delta":{"content":", world"},"finish_reason":null}]}"#,
    "",
    #"data: {"id":"c1","object":"chat.completion.chunk","choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}"#,
    "",
    #"data: {"id":"c1","object":"chat.completion.chunk","choices":[],"usage":{"prompt_tokens":9,"completion_tokens":3,"total_tokens":12}}"#,
    "",
    "data: [DONE]",
    "",
  ]
}
