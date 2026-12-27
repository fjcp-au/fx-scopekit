import Foundation
import MacsSharedCore
import Testing

@testable import MicroProtocol

private extension MicaTranscript {
  /// A wire message, as a session would hand it over.
  func apply(_ message: MicaMessage) { apply(.message(message)) }
}

/// Usage limits and the cold-resume gate on MICA's wire (fx-microprotocol 6.6.0,
/// `docs/limits.md`): the `limit` event and `approve`'s `choices` and `default`.
@MainActor struct LimitsTests {
  private func running() -> MicaTranscript {
    let transcript = MicaTranscript()
    transcript.started()
    return transcript
  }

  private func message(_ json: String) throws -> MicaMessage {
    try #require(MicaMessage(line: json))
  }

  // MARK: The limit event

  @Test func aWindowLimitDecodesWithEveryField() throws {
    let line = #"{"type":"limit","limit":{"kind":"window","source":"claude-subscription","window":"five_hour","resets_at":1795688400,"topup":true,"message":"You've hit your session limit","since":"2026-11-26 14:07:54+08:00","beacon_to":"arch/comms"}}"#
    guard case .limit(let limit?) = try message(line) else {
      Issue.record("not a limit")
      return
    }
    #expect(limit.kind == .window)
    #expect(limit.source == "claude-subscription" && limit.provider == nil)
    #expect(limit.window == "five_hour")
    #expect(limit.resetsAt == Date(timeIntervalSince1970: 1_795_688_400))
    #expect(limit.topup)
    #expect(limit.message == "You've hit your session limit")
    #expect(limit.since == "2026-11-26 14:07:54+08:00")
    #expect(limit.beaconTo == "arch/comms")
    #expect(limit.status == LimitStatus(kind: .window, resetsAt: limit.resetsAt, topup: true))
  }

  @Test func aCreditLimitHasNoResetAndNoTopupFlag() throws {
    let line = #"{"type":"limit","limit":{"kind":"credit","provider":"anthropic-opus","since":"2026-11-26 14:07:54+08:00"}}"#
    guard case .limit(let limit?) = try message(line) else {
      Issue.record("not a limit")
      return
    }
    #expect(limit.kind == .credit && limit.provider == "anthropic-opus")
    #expect(limit.resetsAt == nil && !limit.topup && limit.beaconTo == nil)
    #expect(limit.status.words(timeZone: .gmt) == "Limited · out of credit")
  }

  @Test func theBareEventMeansNotLimited() throws {
    #expect(try message(#"{"type":"limit"}"#) == .limit(nil))
    #expect(try message(#"{"type":"limit","limit":null}"#) == .limit(nil))
  }

  @Test func anUnknownKindAndAMissingOneReadAsOtherButStillLimited() throws {
    guard case .limit(let odd?) = try message(#"{"type":"limit","limit":{"kind":"tokens-per-decade"}}"#),
      case .limit(let none?) = try message(#"{"type":"limit","limit":{}}"#)
    else {
      Issue.record("an object is a limit")
      return
    }
    #expect(odd.kind == .other && none.kind == .other)
  }

  @Test func aWrongTypedFieldIsAbsentNotAFailure() throws {
    guard case .limit(let limit?) = try message(#"{"type":"limit","limit":{"kind":"window","resets_at":"soon","topup":"yes","window":5}}"#)
    else {
      Issue.record("not a limit")
      return
    }
    #expect(limit.resetsAt == nil && !limit.topup && limit.window == nil)
  }

  @Test func theTranscriptKeepsTheLastLimit() throws {
    let transcript = running()
    #expect(transcript.limit == nil)
    transcript.apply(
      try message(#"{"type":"limit","limit":{"kind":"credit"}}"#))
    #expect(transcript.limit?.kind == .credit)
    transcript.apply(try message(#"{"type":"limit"}"#))
    #expect(transcript.limit == nil, "the bare event clears it")
  }

  // MARK: Approvals with choices

  private let coldGate = #"{"type":"approve","command":"resume on a cold cache","detail":"182k tokens to re-read uncached","choices":[{"id":"send","label":"Send"},{"id":"compact","label":"Compact first"},{"id":"clear","label":"Clear context"},{"id":"cancel","label":"Cancel"}],"default":"send"}"#

  @Test func theColdGateDecodesItsChoicesInOrderWithTheirDefault() throws {
    guard case .approve(let command, _, _, _, let choices?, _) = try message(coldGate) else {
      Issue.record("no choices")
      return
    }
    #expect(command == "resume on a cold cache")
    #expect(choices.items.map(\.id) == ["send", "compact", "clear", "cancel"])
    #expect(choices.items.map(\.label) == ["Send", "Compact first", "Clear context", "Cancel"])
    #expect(choices.defaultID == MicaChoices.send)
    #expect(choices.defaultChoice == MicaChoice(id: "send", label: "Send"))
    #expect(choices.cancelChoice == MicaChoice(id: "cancel", label: "Cancel"))
  }

  @Test func aPlainApprovalKeepsYesAndNo() throws {
    guard case .approve(_, _, _, _, let choices, _) = try message(
      #"{"type":"approve","command":"git push","detail":"{}"}"#)
    else {
      Issue.record("not an approve")
      return
    }
    #expect(choices == nil)
    // an empty list, or one of entries with no id, is no choices either
    #expect(MicaChoices(items: []) == nil)
    guard case .approve(_, _, _, _, let empty, _) = try message(
      #"{"type":"approve","command":"c","detail":"d","choices":[{"label":"no id"}],"default":"x"}"#)
    else {
      Issue.record("not an approve")
      return
    }
    #expect(empty == nil)
  }

  @Test func aDefaultThatNamesNoChoiceReadsAsTheFirst() throws {
    let two = [MicaChoice(id: "a", label: "A"), MicaChoice(id: "b", label: "B")]
    #expect(MicaChoices(items: two)?.defaultID == "a", "no default: the first")
    #expect(MicaChoices(items: two, defaultID: "b")?.defaultID == "b")
    #expect(MicaChoices(items: two, defaultID: "zzz")?.defaultID == "a")
    #expect(MicaChoices(items: two)?.cancelChoice == nil, "a gate with no cancel has none")
  }

  @Test func aRepeatedIdKeepsItsFirstAndALabelDefaultsToTheId() throws {
    guard case .approve(_, _, _, _, let choices?, _) = try message(
      #"{"type":"approve","command":"c","detail":"d","choices":[{"id":"x","label":"One"},{"id":"x","label":"Two"},{"id":"y"}]}"#)
    else {
      Issue.record("no choices")
      return
    }
    #expect(choices.items == [MicaChoice(id: "x", label: "One"), MicaChoice(id: "y", label: "y")])
  }

  @Test func theAnswerIsTheChosenIdAndOnlyOfferedOnes() throws {
    guard case .approve(_, _, _, _, let choices?, _) = try message(coldGate) else { return }
    let compact = try #require(choices.choice(id: "compact"))
    #expect(choices.answer(for: compact) == "compact")
    #expect(choices.answer(for: MicaChoice(id: "delete", label: "Delete")) == nil)
    #expect(choices.choice(id: "y") == nil, "an id is never an old answer")
  }

  @Test func theTranscriptHoldsTheOpenGatesChoicesAndDropsThemWithTheGate() throws {
    let transcript = running()
    transcript.apply(try message(coldGate))
    #expect(transcript.gate == .approve(command: "resume on a cold cache", detail: "182k tokens to re-read uncached"))
    #expect(transcript.gateChoices?.defaultID == "send")
    // a plain approval after it has none
    transcript.apply(try message(#"{"type":"approve","command":"ls","detail":""}"#))
    #expect(transcript.gateChoices == nil)
    transcript.apply(try message(coldGate))
    transcript.apply(try message(#"{"type":"reply","request":"which?"}"#))
    #expect(transcript.gateChoices == nil, "not an approval")
  }

  /// The label of the last row, as a decision's.
  private func lastDecision(_ transcript: MicaTranscript) -> String? {
    if case .decision(let label)? = transcript.entries.last?.content { label } else { nil }
  }

  @Test func answeringWithAChoiceDrawsThatChoicesLabel() throws {
    let transcript = running()
    transcript.apply(try message(coldGate))
    #expect(transcript.decide("compact") == .decision("compact"), "the id is what is sent")
    #expect(lastDecision(transcript) == "Compact first")
    transcript.apply(try message(coldGate))
    _ = transcript.decide("cancel", comment: "later")
    #expect(lastDecision(transcript) == "Cancel: later")
  }

  @Test func aPlainYOnAGateWithChoicesIsTheDefaultsLabelAndNIsDenied() throws {
    let transcript = running()
    transcript.apply(try message(coldGate))
    #expect(transcript.decide("y") == .decision("y"))
    #expect(lastDecision(transcript) == "Send")
    transcript.apply(try message(coldGate))
    _ = transcript.decide("n")
    #expect(lastDecision(transcript) == "Denied")
  }

  @Test func aPlainApprovalIsLabelledAsBefore() throws {
    let transcript = running()
    transcript.apply(try message(#"{"type":"approve","command":"ls","detail":""}"#))
    _ = transcript.decide("y")
    #expect(lastDecision(transcript) == "Approved")
  }

  @Test func aReplayedColdGateAnswerSaysItsLabelAndOthersAreAsBefore() {
    #expect(MicaTranscript.decisionLabel(answer: "compact", approved: false) == "Compact first")
    #expect(MicaTranscript.decisionLabel(answer: "clear: tidy", approved: false) == "Clear context: tidy")
    #expect(MicaTranscript.decisionLabel(answer: "send", approved: true) == "Send")
    #expect(MicaTranscript.decisionLabel(answer: "n", approved: false) == "Denied")
    #expect(MicaTranscript.decisionLabel(answer: "nope", approved: false) == "Denied")
    #expect(MicaTranscript.decisionLabel(answer: "y", approved: true) == "Approved")
  }

  @Test func anOlderApproveStillEqualsTheOneItWas() throws {
    #expect(
      try message(#"{"type":"approve","command":"c","detail":"d","ask":"17"}"#)
        == .approve(command: "c", detail: "d", ask: "17"))
  }
}
