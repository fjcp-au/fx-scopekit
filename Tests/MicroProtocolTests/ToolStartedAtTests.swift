import Foundation
import Testing

@testable import MicroProtocol

/// `MicaTranscript.toolStartedAt` (item 140832): when the oldest open tool call began, kept
/// from the banners and results themselves.
@MainActor
struct ToolStartedAtTests {
  private final class HandClock { var now = 100.0 }

  private func running() -> (MicaTranscript, HandClock) {
    let t = MicaTranscript()
    t.started()
    let clock = HandClock()
    t.streamClock = { clock.now }
    t.bookStreamFlush = { _, _ in }
    t.apply(.message(.prompt(percent: 0, provider: "", conversation: "")))
    return (t, clock)
  }

  private func banner(_ t: MicaTranscript, _ call: String?) {
    t.apply(.message(.toolBanner(name: "RUN SHELL", args: "x", attention: .plain, call: call)))
  }

  private func result(_ t: MicaTranscript, _ call: String?) {
    t.apply(.message(.toolResult(tool: "RUN SHELL", ok: true, summary: "", call: call)))
  }

  @Test func noCallIsOpenAtFirst() {
    let (t, _) = running()
    #expect(t.toolStartedAt == nil)
  }

  @Test func aBannerSetsItAndItsResultClearsIt() {
    let (t, clock) = running()
    banner(t, "c1")
    #expect(t.toolStartedAt == 100)
    clock.now = 103
    result(t, "c1")
    #expect(t.toolStartedAt == nil)
  }

  @Test func itIsKeptWhileASecondCallOpensAndWhileOneStaysOpen() {
    let (t, clock) = running()
    banner(t, "c1")
    clock.now = 102
    banner(t, "c2")
    #expect(t.toolStartedAt == 100, "the oldest open call")
    clock.now = 104
    result(t, "c1")
    #expect(t.toolStartedAt == 102, "the other call is still open")
    result(t, "c2")
    #expect(t.toolStartedAt == nil)
  }

  @Test func aCallWithoutAnIdIsOneCallThatItsResultEnds() {
    let (t, clock) = running()
    banner(t, nil)
    #expect(t.toolStartedAt == 100)
    clock.now = 101
    banner(t, nil)
    #expect(t.toolStartedAt == 100, "a second call-less banner doesn't restart it")
    result(t, nil)
    #expect(t.toolStartedAt == nil)
  }

  @Test func theSameBannerTwiceDoesNotRestartIt() {
    let (t, clock) = running()
    banner(t, "c1")
    clock.now = 105
    banner(t, "c1")
    #expect(t.toolStartedAt == 100)
  }

  @Test func thePromptClearsItWhenAResultNeverCame() {
    let (t, _) = running()
    banner(t, "c1")
    #expect(t.toolStartedAt != nil)
    t.apply(.message(.prompt(percent: 1, provider: "", conversation: "")))
    #expect(t.toolStartedAt == nil)
  }

  @Test func aResetClearsIt() {
    let (t, _) = running()
    banner(t, "c1")
    t.clear()
    #expect(t.toolStartedAt == nil)
  }
}
