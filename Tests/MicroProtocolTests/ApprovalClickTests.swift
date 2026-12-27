import Foundation
import MacsSharedCore
import MicroProtocol
import Testing

/// An approval clicked in a notification reaches the agent (110915; fx-microprotocol's
/// `docs/approve-five-minutes.md`): the gate's `five_minutes`, the fallback that matches the
/// macro harness, and a refused answer that puts the approval back.
@MainActor
struct ApprovalClickTests {
  private let toolLine = "remember --- /remember 2026-12-06"

  private func running() -> MicaTranscript {
    let transcript = MicaTranscript()
    transcript.started()
    return transcript
  }

  private func apply(_ transcript: MicaTranscript, _ messages: MicaMessage...) {
    for message in messages { transcript.apply(.message(message)) }
  }

  // MARK: the wire

  @Test func fiveMinutesIsAbsentTrueOrFalse() {
    #expect(
      MicaMessage(line: #"{"type":"approve","command":"c","detail":""}"#)
        == .approve(command: "c", detail: ""), "absent: an older micro harness")
    #expect(
      MicaMessage(line: #"{"type":"approve","command":"c","detail":"","five_minutes":false}"#)
        == .approve(command: "c", detail: "", fiveMinutes: false))
    #expect(
      MicaMessage(line: #"{"type":"approve","command":"c","detail":"","five_minutes":true}"#)
        == .approve(command: "c", detail: "", fiveMinutes: true))
  }

  // MARK: the offer

  @Test func theGatesWordDecidesTheButton() {
    #expect(!ApprovalOffer(fiveMinutes: false).offersFiveMinutes(command: "run-shell: ls"))
    #expect(ApprovalOffer(fiveMinutes: true).offersFiveMinutes(command: "run-shell: ls"))
    #expect(
      !ApprovalOffer(readPassHost: "h", fiveMinutes: true).offersFiveMinutes(command: "c"),
      "a read-pass gate never offers it")
    #expect(!ApprovalOffer(fiveMinutes: false).offersFiveMinutes)
  }

  @Test func withoutTheWordTheFallbackMatchesTheMacroHarness() {
    let offer = ApprovalOffer()
    #expect(!offer.offersFiveMinutes(command: toolLine), "a toolbox's gated line opens no pass")
    #expect(!offer.offersFiveMinutes(command: "set-pacing: finish"))
    #expect(!offer.offersFiveMinutes(command: "chrome-open"))
    #expect(offer.offersFiveMinutes(command: "run-shell: ls"))
    #expect(offer.offersFiveMinutes(command: "MCP server docs: search"))
    #expect(
      offer.offersFiveMinutes(command: "run-shell: echo a --- b"), "a shell line is not a tool line")
  }

  @Test func theTranscriptOffersWhatTheRequestSaid() {
    let t = running()
    apply(t, .approve(command: toolLine, detail: "", fiveMinutes: false))
    #expect(t.approvalOffer?.offersFiveMinutes(command: toolLine) == false)
    apply(t, .approve(command: toolLine, detail: ""))
    #expect(t.approvalOffer?.offersFiveMinutes(command: toolLine) == false, "by the fallback")
  }

  // MARK: a refused answer

  @Test func aRefusedApprovalComesBack() {
    let t = running()
    apply(t, .approve(command: toolLine, detail: "d", ask: "a1", fiveMinutes: false))
    let input = t.decide("5")
    #expect(t.gate == nil)
    #expect(t.entries.last?.content == .decision("Approved"), "five minutes was never on offer")
    t.refused(input!, message: "the approval opens no five-minute pass")
    #expect(t.gate == .approve(command: toolLine, detail: "d"), "the card comes back")
    #expect(t.approvalOffer?.fiveMinutes == false)
    #expect(t.entries.last?.content == .status("Not sent: the approval opens no five-minute pass."))
    #expect(!t.entries.contains { $0.content == .decision("Approved") }, "the row goes")
    #expect(t.decide("y") == .decision("y"), "and can be answered again")
  }

  @Test func anApprovalAnsweredElsewhereDoesNotComeBack() {
    let t = running()
    apply(t, .approve(command: "c", detail: ""))
    let input = t.decide("y")
    t.gateResolved("approve")
    t.refused(input!, message: "it was already answered")
    #expect(t.gate == nil)
  }

  @Test func aNewerApprovalIsNotReplacedByTheRefusedOne() {
    let t = running()
    apply(t, .approve(command: "old", detail: ""))
    let input = t.decide("y")
    apply(t, .approve(command: "new", detail: ""))
    t.refused(input!, message: "it was already answered")
    #expect(t.gate == .approve(command: "new", detail: ""))
  }

  @Test func aTakenAnswerKeepsItsRow() {
    let t = running()
    apply(t, .approve(command: "c", detail: ""))
    _ = t.decide("y")
    t.decideTaken()
    #expect(t.entries.last?.content == .decision("Approved"))
  }

  @Test func aFiveTakenAsAPlainYesSaysSo() {
    let t = running()
    apply(t, .approve(command: toolLine, detail: ""))
    _ = t.decide("5")
    #expect(
      t.entries.last?.content == .decision("Approved"),
      "no pass by the fallback: the row never claims five minutes, even if decideTaken never runs")
    t.decideTaken(appliedAsPlainYes: true)
    #expect(
      t.entries.last?.content == .decision("Approved: this gate has no five-minute pass"))
  }
}
