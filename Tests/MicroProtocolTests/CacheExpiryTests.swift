import Foundation
import MicroProtocol
import Testing

/// The prompt cache's expiry (`cache_expires_at` on `prompt`, fx-microprotocol 1.92.0):
/// decoded additively, and kept by the transcript as each prompt sets it.
@MainActor
struct CacheExpiryTests {
  static let expiry = Date(timeIntervalSince1970: 1_763_040_000)  // 2025-11-13T13:20:00Z

  private func prompt(_ tail: String) throws -> MicaMessage {
    try #require(
      MicaMessage(
        line: #"{"type":"prompt","percent":42,"marker":"","provider":"claude-code","conversation":"c""#
          + tail + "}"))
  }

  @Test func aTimestampDecodes() throws {
    let message = try prompt(#","cache_expires_at":"2025-11-13T13:20:00Z""#)
    #expect(
      message
        == .prompt(
          percent: 42, provider: "claude-code", conversation: "c",
          cacheExpiresAt: Self.expiry))
    let fractional = try prompt(#","cache_expires_at":"2025-11-13T13:20:00.000+00:00""#)
    guard case .prompt(_, _, _, let at, _, _, _) = fractional else {
      Issue.record("not a prompt")
      return
    }
    #expect(at == Self.expiry, "fractional seconds and an offset too")
  }

  @Test(arguments: [#","cache_expires_at":null"#, "", #","cache_expires_at":"soon""#])
  func nullAbsentOrNonsenseIsNoExpiry(tail: String) throws {
    #expect(
      try prompt(tail)
        == .prompt(percent: 42, provider: "claude-code", conversation: "c"))
  }

  @Test func eachPromptSetsIt() throws {
    let transcript = MicaTranscript()
    transcript.started()
    #expect(transcript.cacheExpiresAt == nil)
    transcript.apply(.message(try prompt(#","cache_expires_at":"2025-11-13T13:20:00Z""#)))
    #expect(transcript.cacheExpiresAt == Self.expiry)
    #expect(transcript.contextPercent == 42)

    // A turn, then the next prompt: a new expiry restarts the countdown.
    #expect(transcript.submit("hi") == .line("hi"))
    #expect(transcript.cacheExpiresAt == Self.expiry, "kept through the turn")
    transcript.apply(.message(try prompt(#","cache_expires_at":"2025-11-13T13:25:00Z""#)))
    #expect(transcript.cacheExpiresAt == Self.expiry.addingTimeInterval(300))

    // A provider with no stated lifetime: nothing.
    transcript.apply(.message(try prompt(#","cache_expires_at":null"#)))
    #expect(transcript.cacheExpiresAt == nil)
  }

  /// fx-microprotocol 1.92.0's catalog lines, verbatim (the pinned catalog copy predates
  /// them).
  @Test func theCatalogsLinesDecode() throws {
    let stated = try #require(
      MicaMessage(
        line: #"{"type": "prompt", "percent": 42, "marker": "", "provider": "claude-code", "conversation": "ui-split", "cache_expires_at": "2026-11-13T13:20:00Z"}"#))
    guard case .prompt(42, "claude-code", "ui-split", let at, _, _, _) = stated else {
      Issue.record("not the prompt: \(stated)")
      return
    }
    #expect(at == ISO8601DateFormatter().date(from: "2026-11-13T13:20:00Z"))
    let none = try #require(
      MicaMessage(
        line: #"{"type": "prompt", "percent": 12, "marker": "", "provider": "anthropic-opus", "conversation": "ui-split", "cache_expires_at": null}"#))
    #expect(
      none
        == .prompt(
          percent: 12, provider: "anthropic-opus", conversation: "ui-split"))
  }
}
