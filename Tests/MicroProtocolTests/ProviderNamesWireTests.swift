import Foundation
import Testing

import MicroProtocol

/// `display_name` and `model` on `provider-changed` (fx-microprotocol 7.17.0).
@MainActor
struct ProviderNamesWireTests {
  @Test func aProviderChangedCarriesTheDisplayNameAndModel() {
    #expect(
      MicaMessage(
        line:
          #"{"type":"provider-changed","name":"claude-code/opus","display_name":"Claude Code","model":"claude-opus-5-5"}"#
      )
        == .providerChanged(
          name: "claude-code/opus", displayName: "Claude Code", model: "claude-opus-5-5"))
  }

  @Test func aLineWithoutThemIsAnOlderMICAs() {
    #expect(MicaMessage(line: #"{"type":"provider-changed","name":"a"}"#) == .providerChanged(name: "a"))
    #expect(
      MicaMessage(line: #"{"type":"provider-changed","name":"a","display_name":"","model":4}"#)
        == .providerChanged(name: "a"))
  }

  @Test func hostileValuesAreCleanedAndCut() {
    let long = String(repeating: "q", count: 300)
    let line =
      #"{"type":"provider-changed","name":"a","display_name":"X\u001b[1mY","model":"m\u0007/"#
      + long + #""}"#
    guard case .providerChanged(_, _, _, _, _, _, let shown, let model)? = MicaMessage(line: line)
    else {
      Issue.record("not a provider-changed")
      return
    }
    #expect(shown == "X[1mY")
    #expect(model?.count == 128)
    #expect(model?.hasPrefix("m/q") == true)
  }

  @Test func theTranscriptKeepsTheLastOnes() {
    let t = MicaTranscript()
    t.started()
    #expect(t.providerDisplayName == nil)
    #expect(t.model == nil)
    t.apply(.message(.providerChanged(name: "a", displayName: "Fireworks", model: "accounts/f/m")))
    #expect(t.providerDisplayName == "Fireworks")
    #expect(t.model == "accounts/f/m")
    t.apply(.message(.providerChanged(name: "b")))
    #expect(t.providerDisplayName == nil, "a line that leaves them out clears them, as tier does")
    #expect(t.model == nil)
  }
}
