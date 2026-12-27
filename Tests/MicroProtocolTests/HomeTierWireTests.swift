import Foundation
import Testing

import MicroProtocol

/// `home` on `cwd-changed` and `tier` on `provider-changed` (fx-microprotocol 6.8.0).
@MainActor
struct HomeTierWireTests {
  @Test func aCwdChangedCarriesTheHome() {
    #expect(
      MicaMessage(line: #"{"type":"cwd-changed","cwd":"docs","home":"tools/x"}"#)
        == .cwdChanged(cwd: "docs", home: "tools/x"))
    #expect(
      MicaMessage(line: #"{"type":"cwd-changed","cwd":".","home":"."}"#)
        == .cwdChanged(cwd: ".", home: "."), "the default too")
  }

  @Test func aCwdChangedWithoutAHomeIsAnOlderMICAs() {
    #expect(MicaMessage(line: #"{"type":"cwd-changed","cwd":"docs"}"#) == .cwdChanged(cwd: "docs"))
    #expect(
      MicaMessage(line: #"{"type":"cwd-changed","cwd":"docs","home":""}"#) == .cwdChanged(cwd: "docs"))
    #expect(
      MicaMessage(line: #"{"type":"cwd-changed","cwd":"docs","home":3}"#) == .cwdChanged(cwd: "docs"))
    #expect(
      MicaMessage(line: #"{"type":"cwd-changed","home":"x"}"#) != .cwdChanged(cwd: "x", home: "x"),
      "the cwd is still needed")
  }

  @Test func theTranscriptKeepsTheHomeBesideTheWorkingDirectory() {
    let t = MicaTranscript()
    t.started()
    #expect(t.homeDirectory == nil)
    t.apply(.message(.cwdChanged(cwd: "docs", home: "tools/x")))
    #expect(t.workingDirectory == "docs")
    #expect(t.homeDirectory == "tools/x")
    t.apply(.message(.cwdChanged(cwd: "tools/x", home: nil)))
    #expect(t.workingDirectory == "tools/x")
    #expect(t.homeDirectory == "tools/x", "a line without one keeps the last")
  }

  @Test func aProviderChangedCarriesTheTier() {
    #expect(
      MicaMessage(line: #"{"type":"provider-changed","name":"claude-code","tier":"large"}"#)
        == .providerChanged(name: "claude-code", tier: "large"))
    #expect(
      MicaMessage(line: #"{"type":"provider-changed","name":"a","usage_limits":true,"tier":"small"}"#)
        == .providerChanged(name: "a", usageLimits: true, tier: "small"))
    #expect(MicaMessage(line: #"{"type":"provider-changed","name":"a"}"#) == .providerChanged(name: "a"))
    #expect(
      MicaMessage(line: #"{"type":"provider-changed","name":"a","tier":""}"#) == .providerChanged(name: "a"))
  }

  @Test func theTranscriptTakesTheTierWithTheProvider() {
    let t = MicaTranscript()
    t.started()
    #expect(t.tier == nil)
    t.apply(.message(.providerChanged(name: "claude-code", tier: "large")))
    #expect(t.tier == "large")
    #expect(t.provider == "claude-code")
    t.apply(.message(.providerChanged(name: "anthropic")))
    #expect(t.tier == nil, "a provider that names none clears it")
  }
}
