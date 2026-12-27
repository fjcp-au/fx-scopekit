import Foundation


/// One provider's API: send a conversation and get its answer as a stream of events; list its models.
///
/// The key is passed in with each call; a client never stores it. A call without a key fails with `NanoError.noKey` before anything is sent, unless the provider does not require one.
public protocol NanoProviderClient: Sendable {
  var provider: NanoProvider { get }

  /// Sends the conversation's messages and streams the answer. The stream ends with `.finished`, or throws a `NanoError`; text that came before an error was already yielded. Cancelling the consuming task ends the request.
  func stream(
    _ conversation: NanoConversation, apiKey: String?, options: NanoOptions
  ) -> AsyncThrowingStream<NanoStreamEvent, Error>

  /// The provider's models, all pages of them.
  func models(apiKey: String?) async throws -> [NanoModel]
}


extension NanoProviderClient {
  /// `stream(_:apiKey:options:)` with the default options.
  public func stream(
    _ conversation: NanoConversation, apiKey: String?
  ) -> AsyncThrowingStream<NanoStreamEvent, Error> {
    stream(conversation, apiKey: apiKey, options: NanoOptions())
  }
}


/// Makes the client for a provider's kind.
public enum NanoClients {
  public static func make(
    for provider: NanoProvider, transport: any NanoTransport = URLSessionNanoTransport()
  ) -> any NanoProviderClient {
    switch provider.kind {
    case .anthropic:
      return AnthropicClient(provider: provider, transport: transport)
    case .openAICompatible:
      return OpenAICompatibleClient(provider: provider, transport: transport)
    }
  }
}


/// What the answer to one conversation came to.
public struct NanoAnswer: Equatable, Sendable {
  public var text = ""
  public var stopReason: NanoStopReason?
  public var usage: NanoUsage?
  /// True when the answer did not finish: it was cancelled, or the stream broke. `text` holds what came.
  public var cutOff = false
  /// What broke the stream, if anything did; nil for a cancellation.
  public var error: NanoError?

  public init() {}

  /// Whether nothing came.
  public var isEmpty: Bool { text.isEmpty }

  /// The assistant message to add to the conversation.
  public func message(created: Date = Date()) -> NanoMessage {
    NanoMessage(
      role: .assistant, text: text, created: created, cutOff: cutOff, stopReason: stopReason,
      usage: usage)
  }

  /// Reads a stream to its end. Never throws: an error or a cancellation ends it with what came marked cut off. `onText` is called with each piece as it arrives.
  public static func collect(
    _ stream: AsyncThrowingStream<NanoStreamEvent, Error>,
    onText: (@Sendable (String) -> Void)? = nil
  ) async -> NanoAnswer {
    var answer = NanoAnswer()
    var finished = false
    do {
      for try await event in stream {
        switch event {
        case .text(let piece):
          answer.text += piece
          onText?(piece)
        case .finished(let reason, let usage):
          answer.stopReason = reason
          answer.usage = usage
          finished = true
        }
      }
    } catch is CancellationError {
      // cut off, below
    } catch {
      answer.error = NanoErrorMapper.wrap(error, secret: nil)
    }
    answer.cutOff = !finished
    return answer
  }
}
