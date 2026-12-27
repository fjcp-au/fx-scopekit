import Foundation
import MicroProtocol
import Testing

/// `context-status` (fx-microprotocol 1.103.0): the context percentage and cache expiry
/// mid-turn. Both fields optional; the transcript keeps the last of each, and the next
/// `prompt` overrides them.
@MainActor
struct ContextStatusTests {
  static let expiry = ISO8601DateFormatter().date(from: "2026-11-13T13:20:00Z")

  private func status(_ line: String) throws -> MicaMessage {
    try #require(MicaMessage(line: line))
  }

  @Test func theCatalogLinesDecode() throws {
    let both = try status(
      #"{"type": "context-status", "percent": 37, "cache_expires_at": "2026-11-13T13:20:00Z"}"#)
    #expect(both == .contextStatus(percent: 37, cacheExpiresAt: Self.expiry))
    let percentOnly = try status(#"{"type": "context-status", "percent": 38}"#)
    #expect(percentOnly == .contextStatus(percent: 38, cacheExpiresAt: nil))
    let neither = try status(#"{"type": "context-status"}"#)
    #expect(neither == .contextStatus(percent: nil, cacheExpiresAt: nil))
    #expect(!both.isGateRequest)
  }

  @Test func theTranscriptKeepsTheLastOfEachField() throws {
    let transcript = MicaTranscript()
    transcript.apply(.message(.contextStatus(percent: 37, cacheExpiresAt: Self.expiry)))
    #expect(transcript.contextPercent == 37)
    #expect(transcript.cacheExpiresAt == Self.expiry)
    // percent alone moves the percent and leaves the expiry
    transcript.apply(.message(.contextStatus(percent: 38, cacheExpiresAt: nil)))
    #expect(transcript.contextPercent == 38)
    #expect(transcript.cacheExpiresAt == Self.expiry)
    // neither changes nothing
    transcript.apply(.message(.contextStatus(percent: nil, cacheExpiresAt: nil)))
    #expect(transcript.contextPercent == 38)
    #expect(transcript.cacheExpiresAt == Self.expiry)
    // the next prompt overrides both
    transcript.apply(
      .message(
        .prompt(
          percent: 40, provider: "p", conversation: "c", cacheExpiresAt: nil)))
    #expect(transcript.contextPercent == 40)
    #expect(transcript.cacheExpiresAt == nil)
  }

  @Test func theEstimateFlagIsDecodedAndClearedByTheFirstRealFigure() throws {
    let status = try #require(
      MicaMessage(
        line: #"{"type": "context-status", "percent": 38, "tokens": 90000, "estimate": true}"#))
    #expect(status == .contextStatus(percent: 38, cacheExpiresAt: nil, tokens: 90_000, estimate: true))
    let prompt = try #require(
      MicaMessage(
        line: #"{"type": "prompt", "percent": 38, "marker": "", "provider": "p", "conversation": "c", "estimate": true}"#))
    #expect(prompt == .prompt(percent: 38, provider: "p", conversation: "c", estimate: true))
    let real = try #require(
      MicaMessage(line: #"{"type": "context-status", "percent": 40, "tokens": 100}"#))
    #expect(real == .contextStatus(percent: 40, cacheExpiresAt: nil, tokens: 100))

    let transcript = MicaTranscript()
    #expect(!transcript.contextIsEstimate)
    transcript.apply(.message(prompt))
    #expect(transcript.contextIsEstimate)
    // no percent: the flag stays as it was
    transcript.apply(.message(.contextStatus(percent: nil, cacheExpiresAt: nil)))
    #expect(transcript.contextIsEstimate)
    transcript.apply(.message(status))
    #expect(transcript.contextIsEstimate)
    transcript.apply(.message(real))
    #expect(!transcript.contextIsEstimate)
    #expect(transcript.contextPercent == 40)
  }

  @Test func noOverMaxWarningOnAnEstimate() {
    let transcript = MicaTranscript()
    transcript.apply(
      .message(
        .contextStatus(
          percent: 90, cacheExpiresAt: nil, tokens: 200_000, maxTokens: 100_000, estimate: true)))
    #expect(!transcript.contextOverMax)
    transcript.apply(
      .message(.contextStatus(percent: 90, cacheExpiresAt: nil, tokens: 200_000)))
    #expect(transcript.contextOverMax)
  }
}
