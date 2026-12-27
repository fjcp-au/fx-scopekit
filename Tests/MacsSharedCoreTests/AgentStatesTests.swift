import Foundation
import MacsSharedCore
import Testing

/// The agent states design (29 Nov 2026): held and stopped, the shared words and glyphs,
/// and limited's tone by its kind.
struct AgentStatesTests {
  private let stopped = AgentStop(state: .stopped, by: "felix")
  private let pending = AgentStop(state: .pending, by: "felix")

  @Test func aStoppedAgentIsStoppedWhateverItWasDoing() {
    for state in ["idle", "limited", "paused"] {  // at its prompt
      #expect(
        SessionStatusKind(harnessState: state, activity: nil, held: .pace, stop: stopped)
          == .stopped, "\(state)")
    }
  }

  @Test func aStopDoesNotCoverARunningTurn() {
    for state in ["working", nil] as [String?] {
      let kind = SessionStatusKind(harnessState: state, activity: nil, held: nil, stop: stopped)
      #expect(kind == (state == nil ? .starting : .working))
    }
  }

  @Test func aHeldRowKeepsTheHoldsWords() {
    #expect(SessionStatusKind.held.words(hold: .other("x")) == "Held")
    #expect(SessionStatusKind.held.words(hold: .pace) == "Waiting for a slot")
    #expect(SessionStatusKind.held.words() == "Waiting for a slot")
  }

  @Test func anUnknownRowKeepsItsPlainCircle() {
    #expect(SessionStatusKind.unknown.glyph == "circle")
  }

  @Test func aWindowLimitSortsBetweenStartingAndHeld() {
    typealias Row = (kind: SessionStatusKind, limit: LimitStatus?)
    let window: Row = (.limited, LimitStatus(kind: .window))
    let credit: Row = (.limited, LimitStatus(kind: .credit))
    let starting: Row = (.starting, nil)
    let held: Row = (.held, nil)
    let failed: Row = (.failed, nil)
    let working: Row = (.working, nil)
    #expect(SessionStatusKind.mostUrgent(rows: [window, failed])?.kind == .failed)
    #expect(SessionStatusKind.mostUrgent(rows: [window, working])?.kind == .working)
    #expect(SessionStatusKind.mostUrgent(rows: [window, starting])?.kind == .starting)
    #expect(SessionStatusKind.mostUrgent(rows: [held, window])?.kind == .limited)
    #expect(SessionStatusKind.mostUrgent(rows: [credit, failed])?.limit?.kind == .credit)
    #expect(SessionStatusKind.mostUrgent(rows: [Row?]()) == nil)
    let only = SessionStatusKind.mostUrgent(rows: [window])
    #expect(only?.kind.tone(limit: only?.limit) == .idle)
  }

  @Test func aQuestionOrAnApprovalOutranksAStop() {
    #expect(
      SessionStatusKind(harnessState: "approval", activity: nil, held: nil, stop: stopped)
        == .approval)
    #expect(
      SessionStatusKind(harnessState: "waiting", activity: nil, held: nil, stop: stopped)
        == .waiting)
  }

  @Test func aPendingStopChangesNoKindAndFlagsTheWorkingOne() {
    #expect(
      SessionStatusKind(harnessState: "working", activity: nil, held: nil, stop: pending)
        == .working)
    #expect(SessionStatusKind.isStopping(stop: pending))
    #expect(!SessionStatusKind.isStopping(stop: stopped))
    #expect(!SessionStatusKind.isStopping(stop: nil))
    #expect(SessionStatusKind.working.words(stopping: true) == "Working · held after this turn")
    #expect(SessionStatusKind.working.words() == "Working")
  }

  @Test func aHeldAgentIsHeldWhenIdleOrLimited() {
    #expect(
      SessionStatusKind(harnessState: "limited", activity: nil, held: .pace, stop: nil) == .held,
      "a window limit past its reset, the pacer holding the try")
    #expect(SessionStatusKind(harnessState: "limited", activity: nil, held: nil, stop: nil) == .limited)
    #expect(
      SessionStatusKind(harnessState: "paused", activity: nil, held: .pace, stop: nil) == .paused)
    #expect(
      SessionStatusKind(harnessState: "idle", activity: nil, held: .pace, stop: nil) == .held)
    #expect(
      SessionStatusKind(harnessState: "working", activity: nil, held: .pace, stop: nil)
        == .working)
    #expect(SessionStatusKind(harnessState: "idle", activity: nil) == .idle)
  }

  @Test func anUnknownStopStateChangesNothing() {
    let stop = AgentStop(state: .other("later"))
    #expect(
      SessionStatusKind(harnessState: "idle", activity: nil, held: nil, stop: stop) == .idle)
    #expect(AgentStop.State(wire: "later").wire == "later")
  }

  @Test func everyStateHasWordsAndAGlyph() {
    for kind in SessionStatusKind.allCases {
      #expect(!kind.words().isEmpty)
      #expect(!kind.glyph.isEmpty)
    }
    #expect(SessionStatusKind.stopped.words() == "Held")
    #expect(SessionStatusKind.stopped.glyph == "stop.circle")
    #expect(SessionStatusKind.held.words() == "Waiting for a slot")
    #expect(SessionStatusKind.held.glyph == "clock")
    #expect(SessionStatusKind.idle.words() == "Idle")
  }

  @Test func limitedIsOrangeOnlyWhenItNeedsTheUser() {
    func limit(_ kind: LimitKind) -> LimitStatus { LimitStatus(kind: kind) }
    #expect(SessionStatusKind.limited.tone(limit: limit(.window)) == .idle)
    #expect(SessionStatusKind.limited.tone(limit: limit(.credit)) == .attention)
    #expect(SessionStatusKind.limited.tone(limit: limit(.cap)) == .attention)
    #expect(SessionStatusKind.limited.tone(limit: limit(.other)) == .attention)
    #expect(SessionStatusKind.limited.tone(limit: nil) == .attention)
    #expect(SessionStatusKind.working.tone(limit: limit(.window)) == .working)
  }
}
