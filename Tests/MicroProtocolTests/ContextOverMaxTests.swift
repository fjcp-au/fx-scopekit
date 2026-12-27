import Foundation
import MicroProtocol
import Testing

/// The context-per-call warning (075218): `tokens` and `max_tokens` on `prompt` and
/// `context-status`, kept by the transcript, and the over-the-maximum test.
@MainActor
struct ContextOverMaxTests {
  private func running() -> MicaTranscript {
    let transcript = MicaTranscript()
    transcript.started()
    return transcript
  }

  private func apply(_ transcript: MicaTranscript, _ line: String) throws {
    transcript.apply(.message(try #require(MicaMessage(line: line))))
  }

  private func prompt(_ tail: String = "") -> String {
    #"{"type":"prompt","percent":42,"provider":"claude-code","conversation":"c""# + tail + "}"
  }

  // MARK: the wire

  @Test func promptDecodesTheFiguresWithAndWithout() throws {
    #expect(
      MicaMessage(line: prompt(#","tokens":134000,"max_tokens":100000"#))
        == .prompt(
          percent: 42, provider: "claude-code", conversation: "c", tokens: 134_000,
          maxTokens: 100_000))
    #expect(
      MicaMessage(line: prompt())
        == .prompt(percent: 42, provider: "claude-code", conversation: "c"),
      "an old micro harness")
  }

  @Test func contextStatusDecodesTheFiguresWithAndWithout() {
    #expect(
      MicaMessage(line: #"{"type":"context-status","percent":50,"tokens":80000,"max_tokens":0}"#)
        == .contextStatus(percent: 50, cacheExpiresAt: nil, tokens: 80_000, maxTokens: 0))
    #expect(
      MicaMessage(line: #"{"type":"context-status","percent":50}"#)
        == .contextStatus(percent: 50, cacheExpiresAt: nil))
  }

  // MARK: the transcript

  @Test func overMeansAboveTheMaximum() throws {
    let t = running()
    #expect(!t.contextOverMax, "no figure yet")
    try apply(t, prompt(#","tokens":134000,"max_tokens":100000"#))
    #expect(t.contextTokens == 134_000)
    #expect(t.contextMaxTokens == 100_000)
    #expect(t.contextOverMax)
    try apply(t, prompt(#","tokens":100000,"max_tokens":100000"#))
    #expect(!t.contextOverMax, "exactly at it is not over")
    try apply(t, prompt(#","tokens":80000,"max_tokens":100000"#))
    #expect(!t.contextOverMax)
  }

  @Test func aMaximumOfZeroTurnsItOff() throws {
    let t = running()
    try apply(t, prompt(#","tokens":134000,"max_tokens":0"#))
    #expect(!t.contextOverMax)
  }

  @Test func aMessageWithoutFiguresKeepsTheLast() throws {
    let t = running()
    try apply(t, prompt(#","tokens":134000,"max_tokens":100000"#))
    try apply(t, #"{"type":"context-status","percent":60}"#)
    #expect(t.contextOverMax, "a mid-turn status without tokens does not clear the flag")
    try apply(t, prompt())
    #expect(t.contextOverMax, "nor does a prompt from an old harness")
  }

  @Test func aContextStatusMovesTheFigure() throws {
    let t = running()
    try apply(t, prompt(#","tokens":50000,"max_tokens":100000"#))
    try apply(t, #"{"type":"context-status","percent":90,"tokens":120000}"#)
    #expect(t.contextOverMax, "a non-claude core's usage")
    try apply(t, prompt(#","tokens":0"#))
    #expect(!t.contextOverMax, "a compaction or a clear sends tokens 0")
  }
}
