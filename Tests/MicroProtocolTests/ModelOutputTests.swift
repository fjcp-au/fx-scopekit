import Foundation
import MicroProtocol
import Testing

/// What the model sends back this turn (`thinking-delta`, `answer-delta`, tool banners):
/// the parts in order, the heading's state, the cap and the clear.
@MainActor
struct ModelOutputTests {
  @MainActor
  private final class Rig {
    let transcript = MicaTranscript()
    var clock = 100.0
    var booked: [@MainActor () -> Void] = []

    init() {
      transcript.started()
      transcript.streamClock = { [unowned self] in self.clock }
      transcript.bookStreamFlush = { [unowned self] _, flush in self.booked.append(flush) }
    }

    /// Applies each message, a redraw interval apart so each one draws.
    func apply(_ messages: MicaMessage...) {
      for message in messages {
        clock += MicaTranscript.streamRedrawInterval + 0.05
        transcript.apply(.message(message))
      }
    }

    func banner(_ name: String) -> MicaMessage {
      .toolBanner(name: name, args: "", attention: .plain)
    }

    var prompt: MicaMessage { .prompt(percent: 1, provider: "p", conversation: "c") }
  }

  @Test func theWireDecodes() {
    #expect(
      MicaMessage(line: #"{"type":"thinking-delta","text":"Hm"}"#) == .thinkingDelta(text: "Hm"))
    #expect(
      MicaMessage(line: #"{"type":"thinking-delta"}"#) == .unknown(type: "thinking-delta"))
  }

  @Test func theTurnsPartsAndStatesComeInOrder() {
    let rig = Rig()
    let t = rig.transcript
    #expect(t.modelOutput == nil)
    rig.apply(.thinkingDelta(text: "Let me "), .thinkingDelta(text: "see."))
    #expect(t.modelOutput?.state == .thinking)
    rig.apply(.answerDelta(text: "Look"), .answerDelta(text: "ing."))
    #expect(t.modelOutput?.state == .answering)
    rig.apply(.answer(text: "Looking."), rig.banner("read-file"))
    #expect(t.modelOutput?.state == .waitingOnTool)
    rig.apply(.thinkingDelta(text: "Next."), .answer(text: "Done."))
    #expect(
      t.modelOutput?.parts == [
        .init(kind: .thinking, text: "Let me see."), .init(kind: .reply, text: "Looking."),
        .init(kind: .tool, text: "read-file"), .init(kind: .thinking, text: "Next."),
        .init(kind: .reply, text: "Done."),
      ], "an answer with no deltas adds its text; one after deltas adds nothing")
    #expect(t.modelOutput?.text == "Let me see.Looking.\n→ read-file\nNext.Done.")
    rig.apply(rig.prompt)
    #expect(t.modelOutput?.state == .done)
    #expect(t.modelOutput?.state.heading == "Model — done")
    #expect(t.modelOutput?.parts.count == 5, "the text stays after the turn")
  }

  @Test func aThinkingDotMovesTheStateOnly() {
    let rig = Rig()
    rig.apply(.thinkingDot)
    #expect(rig.transcript.modelOutput?.state == .thinking)
    #expect(rig.transcript.modelOutput?.isEmpty == true)
  }

  @Test func theNextTurnStartsAfresh() {
    let rig = Rig()
    rig.apply(.thinkingDelta(text: "old"), rig.prompt)
    rig.apply(.thinkingDelta(text: "new"))
    #expect(rig.transcript.modelOutput?.parts == [.init(kind: .thinking, text: "new")])
    #expect(rig.transcript.modelOutput?.state == .thinking)
  }

  @Test func aSubmittedLineClearsItBeforeAnyModelEvent() {
    let rig = Rig()
    rig.apply(.thinkingDelta(text: "old"), rig.prompt)
    #expect(rig.transcript.modelOutput?.state == .done)
    _ = rig.transcript.submit("next")
    #expect(rig.transcript.modelOutput == nil)
  }

  @Test func anotherWindowsLineClearsItButOursDoesNot() {
    let rig = Rig()
    rig.apply(.thinkingDelta(text: "old"), rig.prompt)
    rig.apply(.entry(MicaRecordEntry(seq: 1, at: "", body: .user(text: "from elsewhere"))))
    #expect(rig.transcript.modelOutput == nil)
    _ = rig.transcript.submit("mine")
    rig.apply(.thinkingDelta(text: "new"))
    rig.apply(.entry(MicaRecordEntry(seq: 2, at: "", body: .user(text: "mine"))))
    #expect(rig.transcript.modelOutput?.parts == [.init(kind: .thinking, text: "new")])
  }

  @Test func aCutShortTurnIsEndedNotDone() {
    let rig = Rig()
    rig.apply(.answerDelta(text: "Half"), rig.prompt)
    #expect(rig.transcript.modelOutput?.state == .ended)
  }

  @Test func theCapCutsTheFrontOfAPartNotAWholePart() {
    let rig = Rig()
    rig.apply(
      .thinkingDelta(text: String(repeating: "t", count: 150 * 1024)),
      .answerDelta(text: String(repeating: "r", count: 60 * 1024)))
    let out = rig.transcript.modelOutput
    #expect(out?.cut == true)
    #expect(out?.parts.count == 2, "the thinking keeps its tail")
    let bytes = out?.parts.reduce(0) { $0 + $1.text.utf8.count } ?? 0
    #expect(bytes <= ModelOutput.capBytes)
    #expect(bytes > ModelOutput.capBytes - 8)
  }

  @Test func theProcessEndingEndsIt() {
    let rig = Rig()
    rig.apply(.thinkingDelta(text: "x"))
    rig.transcript.apply(.exited(1))
    #expect(rig.transcript.modelOutput?.state == .ended)
  }

  @Test func clearForgetsIt() {
    let rig = Rig()
    rig.apply(.thinkingDelta(text: "x"))
    rig.transcript.clear()
    #expect(rig.transcript.modelOutput == nil)
  }

  @Test func redrawsAreCoalesced() {
    let rig = Rig()
    let t = rig.transcript
    t.apply(.message(.thinkingDelta(text: "a")))
    #expect(t.modelOutput?.text == "a", "the first draws at once")
    t.apply(.message(.thinkingDelta(text: "b")))
    t.apply(.message(.thinkingDelta(text: "c")))
    #expect(t.modelOutput?.text == "a")
    #expect(rig.booked.count == 1)
    rig.booked.forEach { $0() }
    #expect(t.modelOutput?.text == "abc")
  }

  @Test func aThinkingDeltaDoesNotPulseTheArc() {
    let rig = Rig()
    rig.apply(.thinkingDot)
    let pulse = rig.transcript.thinkingPulse
    rig.apply(.thinkingDelta(text: "a"), .thinkingDelta(text: "b"))
    #expect(rig.transcript.thinkingPulse == pulse)
  }

  @Test func theCapKeepsTheEnd() {
    let rig = Rig()
    let chunk = String(repeating: "x", count: 100 * 1024)
    rig.apply(
      .thinkingDelta(text: chunk), rig.banner("t"), .answerDelta(text: chunk),
      .answerDelta(text: "END"))
    let out = rig.transcript.modelOutput
    #expect(out?.cut == true)
    #expect(out?.text.hasPrefix(ModelOutput.cutNote) == true)
    #expect(out?.text.hasSuffix("END") == true)
    let bytes = out?.parts.reduce(0) { $0 + $1.text.utf8.count } ?? 0
    #expect(bytes <= ModelOutput.capBytes)
  }
}
