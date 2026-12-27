import Foundation
import MacsSharedCore
import MicroProtocol
import Testing

/// The read pass on the approval gate: the optional `read_pass_host` of an `approve`
/// request, and `r` as a decision (fx-microprotocol's `docs/read-pass-answer.md`).
@MainActor
struct ReadPassTests {
  private func running() -> MicaTranscript {
    let transcript = MicaTranscript()
    transcript.started()
    return transcript
  }

  private func apply(_ transcript: MicaTranscript, _ messages: MicaMessage...) {
    for message in messages { transcript.apply(.message(message)) }
  }

  // MARK: the wire

  @Test func theHostIsAbsentPresentOrEmpty() {
    #expect(
      MicaMessage(line: #"{"type":"approve","command":"c","detail":"d"}"#)
        == .approve(command: "c", detail: "d"), "absent: not offered")
    #expect(
      MicaMessage(
        line: #"{"type":"approve","command":"chrome-read-unsandboxed: https://docs.rs/serde","detail":"{}","read_pass_host":"docs.rs"}"#
      )
        == .approve(
          command: "chrome-read-unsandboxed: https://docs.rs/serde", detail: "{}",
          readPassHost: "docs.rs"))
    #expect(
      MicaMessage(
        line: #"{"type":"approve","command":"chrome-tabs-unsandboxed","detail":"{}","read_pass_host":""}"#
      )
        == .approve(
          command: "chrome-tabs-unsandboxed", detail: "{}", readPassHost: ""),
      "offered with no host to name")
    #expect(
      MicaMessage(line: #"{"type":"approve","command":"c","detail":"d","read_pass_host":5}"#)
        == .approve(command: "c", detail: "d"), "a host of the wrong type is absent")
    #expect(
      MicaMessage(
        line: #"{"type":"approve","command":"c","detail":"d","ask":"17","read_pass_host":"h"}"#)
        == .approve(command: "c", detail: "d", ask: "17", readPassHost: "h"), "beside the ask")
  }

  // MARK: the offer

  @Test func theTranscriptOffersTheReadPassOnlyWhereTheRequestDid() {
    let t = running()
    #expect(t.approvalOffer == nil, "no gate")
    apply(t, .approve(command: "c", detail: "d"))
    #expect(t.approvalOffer == ApprovalOffer())
    #expect(t.approvalOffer?.offersFiveMinutes == true)
    #expect(t.approvalOffer?.offersReadPass == false)
    apply(t, .approve(command: "chrome-read", detail: "d", readPassHost: "docs.rs"))
    #expect(t.approvalOffer?.readPassTitle == "Approve reads on docs.rs")
    #expect(t.approvalOffer?.offersFiveMinutes == false)
    // The command matters too (the harness's protocol): no pass opens at a `chrome-*` gate.
    #expect(ApprovalOffer().offersFiveMinutes(command: "fetch-url"))
    #expect(!ApprovalOffer().offersFiveMinutes(command: "chrome-open"))
    #expect(!ApprovalOffer(readPassHost: "docs.rs").offersFiveMinutes(command: "fetch-url"))
    apply(t, .reply(request: "q"))
    #expect(t.approvalOffer == nil, "only an approval has an offer")
    apply(t, .approve(command: "c", detail: "d"))
    #expect(t.approvalOffer?.offersReadPass == false, "a later request does not inherit the host")
  }

  @Test func theOfferNamesTheHostOrLeavesItOut() {
    #expect(ApprovalOffer(readPassHost: "docs.rs").readPassTitle == "Approve reads on docs.rs")
    #expect(ApprovalOffer(readPassHost: "").readPassTitle == "Approve reads")
    #expect(ApprovalOffer(readPassHost: nil).readPassTitle == nil)
    #expect(ApprovalOffer(readPassHost: "docs.rs").readPassHelp?.contains("docs.rs") == true)
    #expect(ApprovalOffer(readPassHost: "").readPassHelp?.contains(" on ") == false)
    #expect(ApprovalOffer(readPassHost: nil).readPassHelp == nil)
    #expect(ApprovalOffer.readPassAnswer == "r")
  }

  // MARK: the answer

  @Test func anRAnswerIsApprovedReadsOnTheHost() {
    let t = running()
    apply(t, .approve(command: "chrome-read", detail: "d", readPassHost: "docs.rs"))
    #expect(t.decide("r") == .decision("r"))
    #expect(t.entries.last?.content == .decision("Approved reads on docs.rs"))
    #expect(t.gate == nil)
    #expect(t.approvalOffer == nil)
  }

  @Test func anRAnswerWithNoHostSaysApprovedReads() {
    let t = running()
    apply(t, .approve(command: "chrome-tabs", detail: "{}", readPassHost: ""))
    #expect(t.decide("r", comment: "ok") == .decision("r: ok"))
    #expect(t.entries.last?.content == .decision("Approved reads: ok"))
  }

  @Test func anRAnswerWhereItWasNotOfferedReadsAsDenied() {
    let t = running()
    apply(t, .approve(command: "c", detail: "d"))
    _ = t.decide("r")
    #expect(t.entries.last?.content == .decision("Denied"))
  }

  @Test func aFiveAtAReadPassPromptIsNotApprovedForFiveMinutes() {
    let t = running()
    apply(t, .approve(command: "chrome-read", detail: "d", readPassHost: "docs.rs"))
    _ = t.decide("5")
    #expect(t.entries.last?.content == .decision("Approved"))
    apply(t, .approve(command: "c", detail: "d"))
    _ = t.decide("5")
    #expect(t.entries.last?.content == .decision("Approved for 5 minutes"), "elsewhere as before")
  }

  @Test func theOtherAnswersReadAsBefore() {
    let t = running()
    apply(t, .approve(command: "chrome-read", detail: "d", readPassHost: "docs.rs"))
    _ = t.decide("y")
    #expect(t.entries.last?.content == .decision("Approved"))
    apply(t, .approve(command: "chrome-read", detail: "d", readPassHost: "docs.rs"))
    _ = t.decide("n", comment: "no")
    #expect(t.entries.last?.content == .decision("Denied: no"))
  }

  @Test func theKeystrokesOfAPhoneCanTakeThePass() {
    let t = running()
    apply(t, .approve(command: "chrome-read", detail: "d", readPassHost: "docs.rs"))
    #expect(t.input(forKeystrokes: "r\r") == .decision("r"))
    #expect(t.entries.last?.content == .decision("Approved reads on docs.rs"))
  }

  @Test func aReplayedRAnswerIsApprovedReads() {
    #expect(
      MicaTranscript.decisionLabel(answer: "r", approved: true) == "Approved reads")
    #expect(
      MicaTranscript.decisionLabel(answer: "r: fine", approved: true) == "Approved reads: fine")
    #expect(
      MicaTranscript.decisionLabel(answer: "r", approved: false) == "Denied")
  }

  // MARK: the plain text

  @Test func thePlainTextListsTheAnswersOffered() {
    let t = running()
    apply(t, .approve(command: "ls", detail: ""))
    #expect(t.plainText == "Approve? ls [y/N/5]")
    apply(t, .approve(command: "chrome-read", detail: "", readPassHost: "docs.rs"))
    #expect(t.plainText == "Approve? chrome-read [y/N/r]")
  }
}
