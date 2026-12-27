import Testing

@testable import MicroProtocol

/// The hello's `ui.arguments` (fx-microprotocol 7.20.0, `docs/slash-arguments.md`).
struct MicaHelloUITests {
  private let line =
    #"{"type":"hello","protocol":2,"version":"7.18.0","ui":{"completions":["provider","agent-wake"],"arguments":{"provider":["default","claude-code","anthropic"],"agent-wake":["current","engineer"],"bad":"x"}}}"#

  @Test func theArgumentsDecode() throws {
    let ui = try #require(MicaHelloUI(line: line))
    #expect(ui.completions == ["provider", "agent-wake"])
    #expect(ui.values(for: "provider") == ["default", "claude-code", "anthropic"])
    #expect(ui.values(for: "/agent-wake") == ["current", "engineer"])
    #expect(ui.values(for: "bad").isEmpty, "a malformed entry is skipped")
    #expect(ui.values(for: "unknown").isEmpty)
  }

  @Test func anOlderHelloHasNoArguments() throws {
    let ui = try #require(
      MicaHelloUI(line: #"{"type":"hello","protocol":2,"version":"1.41.0","ui":{"completions":["provider"]}}"#))
    #expect(ui.arguments.isEmpty)
    #expect(ui.completions == ["provider"])
  }

  @Test func noUIOrNotAHelloIsNil() {
    #expect(MicaHelloUI(line: #"{"type":"hello","protocol":2,"version":"1"}"#) == nil)
    #expect(MicaHelloUI(line: #"{"type":"answer","ui":{}}"#) == nil)
    #expect(MicaHelloUI(line: "nonsense") == nil)
  }

  @Test func aTypedStartNarrowsTheValues() throws {
    let ui = try #require(MicaHelloUI(line: line))
    #expect(ui.completions(for: "provider", startingWith: "C") == ["claude-code"])
    #expect(ui.completions(for: "provider", startingWith: "").count == 3)
  }

  @Test func theHelloMessageCarriesIt() {
    let ui = MicaHelloUI(line: line)
    #expect(ui != nil)
    #expect(
      MicaMessage(line: line)
        == .hello(protocolVersion: 2, version: "7.18.0", features: [], ui: ui))
  }

  @MainActor @Test func theTranscriptKeepsItAndClearsItWithTheFeatures() {
    let t = MicaTranscript()
    t.started()
    #expect(t.helloUI == nil)
    t.apply(.message(MicaMessage(line: line)!))
    #expect(t.helloUI?.values(for: "provider") == ["default", "claude-code", "anthropic"])
    t.apply(.message(.hello(protocolVersion: 2, version: "1.0.0", features: [])))
    #expect(t.helloUI == nil, "a hello with no ui replaces it")
  }
}
