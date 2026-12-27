import Foundation
import MicroProtocol
import Testing

/// The reply as it streams (`answer-delta`, fx-microharness `docs/protocol.md`): a run of
/// deltas draws as `streamingText`, its `answer` replaces it, a run the turn leaves open
/// goes, and redraws are coalesced.
@MainActor
struct StreamingTests {
  /// A running transcript on a hand-driven clock, whose booked redraws wait in `booked`.
  @MainActor
  private final class Rig {
    let transcript = MicaTranscript()
    var clock = 100.0
    var booked: [(delay: Double, flush: @MainActor () -> Void)] = []

    init() {
      transcript.started()
      transcript.streamClock = { [unowned self] in self.clock }
      transcript.bookStreamFlush = { [unowned self] delay, flush in
        self.booked.append((delay, flush))
      }
    }

    func apply(_ messages: MicaMessage...) {
      for message in messages { transcript.apply(.message(message)) }
    }

    /// Runs the booked redraws, as their timers would.
    func runBooked() {
      let due = booked
      booked = []
      for entry in due { entry.flush() }
    }
  }

  @Test func aRunDrawsAsItArrivesAndItsAnswerReplacesIt() {
    let rig = Rig()
    let t = rig.transcript
    rig.apply(.answerDelta(text: "Done.\n\n| file "))
    #expect(t.streamingText == "Done.\n\n| file ", "the first delta draws at once")
    #expect(t.entries.isEmpty, "a delta is never an entry")
    rig.clock += MicaTranscript.streamRedrawInterval + 0.05
    rig.apply(.answerDelta(text: "| lines |"))
    #expect(t.streamingText == "Done.\n\n| file | lines |")
    rig.apply(.answer(text: "Done.\n\n| file | lines |"))
    #expect(t.streamingText == nil)
    #expect(t.streamingRate == nil)
    #expect(t.entries.map(\.content) == [.answer("Done.\n\n| file | lines |")])
  }

  @Test func theAnswerWinsOverWhatWasDrawn() {
    let rig = Rig()
    rig.apply(.answerDelta(text: "|a|b|"), .answer(text: "| a | b |"))
    #expect(rig.transcript.entries.map(\.content) == [.answer("| a | b |")])
  }

  /// Deltas closer together than the redraw interval are drawn together, once, by one
  /// booked redraw; the run's `answer` cancels a redraw still booked.
  @Test func redrawsAreCoalesced() {
    let rig = Rig()
    let t = rig.transcript
    rig.apply(.answerDelta(text: "a"))
    let pulses = t.thinkingPulse
    rig.clock += 0.01
    rig.apply(.answerDelta(text: "b"))
    rig.clock += 0.01
    rig.apply(.answerDelta(text: "c"))
    #expect(t.streamingText == "a", "not redrawn yet")
    #expect(rig.booked.count == 2, "one redraw booked for both, and one for the model output")
    let end = MicaTranscript.streamRedrawInterval - 0.01
    #expect(abs((rig.booked.first?.delay ?? 0) - end) < 1e-9, "for the interval's end")
    #expect(t.thinkingPulse == pulses, "no pulse per delta")
    rig.runBooked()
    #expect(t.streamingText == "abc")
    #expect(t.thinkingPulse == pulses + 1, "one pulse per redraw")
    rig.clock += 0.01
    rig.apply(.answerDelta(text: "d"), .answer(text: "abcd"))
    rig.runBooked()
    #expect(t.streamingText == nil, "a redraw booked for a closed run does nothing")
    #expect(t.entries.map(\.content) == [.answer("abcd")])
  }

  /// The rate: the run's characters over four, over the time since its first delta,
  /// once the run is long enough to measure.
  @Test func theRateComesFromTheDeltasArrival() throws {
    let rig = Rig()
    let t = rig.transcript
    rig.apply(.answerDelta(text: String(repeating: "x", count: 40)))
    #expect(t.streamingRate == nil, "one delta: nothing to measure")
    rig.clock += 0.5
    rig.apply(.answerDelta(text: String(repeating: "y", count: 40)))
    // 80 characters, 20 tokens, in 0.5 s.
    #expect(abs(try #require(t.streamingRate) - 40) < 1e-9)
  }

  /// An interrupted or failed reply: no `answer` closes the run, and the turn's end
  /// drops it; nothing of it is recorded.
  @Test func aRunTheTurnLeavesOpenGoes() {
    let rig = Rig()
    let t = rig.transcript
    rig.apply(.answerDelta(text: "Half a"))
    rig.apply(.notice(text: "[interrupted]", voice: .harness, blankAfter: false, separate: false))
    #expect(t.streamingText == "Half a", "a notice doesn't close it")
    rig.apply(.prompt(percent: 0, provider: "p", conversation: "c"))
    #expect(t.streamingText == nil)
    #expect(!t.entries.contains { if case .answer = $0.content { true } else { false } })

    rig.apply(.answerDelta(text: "again"))
    t.apply(.exited(1))
    #expect(t.streamingText == nil, "the process ending drops it too")
  }

  /// Nothing else lands inside a run; what the transcript must not do is let an event
  /// that isn't the run's own (a dot, usage) disturb it, or make a second run of the
  /// next deltas.
  @Test func eventsAroundARunLeaveItAlone() {
    let rig = Rig()
    let t = rig.transcript
    rig.apply(.toolBanner(name: "READ FILE", args: "a", attention: .plain))
    rig.apply(.answerDelta(text: "One"), .answer(text: "One"))
    rig.apply(.thinkingDot, .toolBanner(name: "READ FILE", args: "b", attention: .plain))
    rig.clock += 1
    rig.apply(.answerDelta(text: "Two"))
    rig.apply(.thinkingDot, .usage(MicaUsage(output: 1)))
    #expect(t.streamingText == "Two", "a fresh run, undisturbed")
    rig.apply(.answer(text: "Two"))
    #expect(
      t.entries.map(\.content) == [
        .tool(name: "READ FILE", args: "a", attention: .plain, log: []), .answer("One"),
        .tool(name: "READ FILE", args: "b", attention: .plain, log: []), .answer("Two"),
      ])
  }

  @Test func aReplayDropsAnOpenRun() {
    let rig = Rig()
    rig.apply(.answerDelta(text: "x"))
    rig.apply(.historyBegin(conversation: "c", reason: .request, tag: nil))
    #expect(rig.transcript.streamingText == nil)
  }
}
