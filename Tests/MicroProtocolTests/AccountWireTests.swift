import Foundation
import Testing

import MacsSharedCore
import MicroProtocol

/// `account` on `provider-changed` (fx-microprotocol 6.17.0, `docs/claude-accounts.md`):
/// the Claude account's name, untrusted, so shown without control characters and cut.
@MainActor
struct AccountWireTests {
  @Test func aProviderChangedCarriesTheAccount() {
    #expect(
      MicaMessage(line: #"{"type":"provider-changed","name":"claude-code/opus","account":"work"}"#)
        == .providerChanged(name: "claude-code/opus", account: "work"))
    #expect(
      MicaMessage(
        line: #"{"type":"provider-changed","name":"a","usage_limits":true,"tier":"large","account":"work-2"}"#)
        == .providerChanged(name: "a", usageLimits: true, tier: "large", account: "work-2"))
  }

  @Test func anAbsentOrEmptyAccountIsNil() {
    #expect(MicaMessage(line: #"{"type":"provider-changed","name":"a"}"#) == .providerChanged(name: "a"))
    #expect(
      MicaMessage(line: #"{"type":"provider-changed","name":"a","account":""}"#)
        == .providerChanged(name: "a"))
    #expect(
      MicaMessage(line: #"{"type":"provider-changed","name":"a","account":null}"#)
        == .providerChanged(name: "a"))
    #expect(
      MicaMessage(line: #"{"type":"provider-changed","name":"a","account":7}"#)
        == .providerChanged(name: "a"), "a wrong type is left out")
  }

  @Test func aHostileAccountIsCleanedAndCut() {
    let hostile = MicaMessage(
      line: #"{"type":"provider-changed","name":"a","account":"w\u001b[31mo\u0007rk"}"#)
    #expect(hostile == .providerChanged(name: "a", account: "w[31mork"), "control characters dropped")
    let long = MicaMessage(
      line: #"{"type":"provider-changed","name":"a","account":"\#(String(repeating: "x", count: 50))"}"#)
    #expect(long == .providerChanged(name: "a", account: String(repeating: "x", count: 32)))
    let only = MicaMessage(line: #"{"type":"provider-changed","name":"a","account":"\u0007\u001b"}"#)
    #expect(only == .providerChanged(name: "a"), "nothing left is absent")
  }

  @Test func theTranscriptTakesTheAccountWithTheProviderAndClearsIt() {
    let t = MicaTranscript()
    t.started()
    #expect(t.account == nil)
    t.apply(.message(.providerChanged(name: "claude-code", account: "work")))
    #expect(t.account == "work")
    t.apply(.message(.providerChanged(name: "claude-code", account: "home")))
    #expect(t.account == "home", "the next provider-changed after a switch updates it in place")
    t.apply(.message(.providerChanged(name: "anthropic")))
    #expect(t.account == nil, "a later event that leaves it out clears it")
    #expect(t.provider == "anthropic")
  }
}
