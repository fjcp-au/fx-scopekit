import MacsSharedCore
import Testing

/// The shared status table (the user, 7 Nov): the urgency order isos's `RowStatus` had, and
/// the colour roles both apps draw.
struct SessionStatusKindTests {
  @Test func theUrgencyOrder() {
    #expect(
      SessionStatusKind.allCases == [
        .approval, .waiting, .limited, .failed, .working, .starting, .held, .idle, .stopped,
        .paused, .unknown, .exited, .elsewhere, .inactive,
      ])
    #expect(SessionStatusKind.approval < .waiting)
    #expect(SessionStatusKind.waiting < .limited && SessionStatusKind.limited < .failed)
  }

  @Test func aLimitedAgentCarriesUpThroughEveryMicrospaceAndMacrospace() {
    // a microspace's rows, then a macrospace's microspaces: limited beats failed, working and idle
    let microspace = SessionStatusKind.mostUrgent([.idle, .limited, .working, .failed])
    #expect(microspace == .limited)
    #expect(SessionStatusKind.mostUrgent([microspace, .idle, nil]) == .limited)
    #expect(SessionStatusKind.mostUrgent([.limited, .waiting]) == .waiting, "a question still leads")
  }

  @Test func limitedIsOrangeWithAnHourglass() {
    #expect(SessionStatusKind.limited.tone == .attention)
    #expect(SessionStatusKind.limited.symbol == "hourglass")
    #expect(SessionStatusKind.allCases.filter { $0.symbol != nil } == [.limited], "only limited")
  }

  @Test func mostUrgentPicksTheFirstAndIgnoresNils() {
    #expect(SessionStatusKind.mostUrgent([.idle, nil, .waiting, .working]) == .waiting)
    #expect(SessionStatusKind.mostUrgent([nil, nil]) == nil)
    #expect(SessionStatusKind.mostUrgent([SessionStatusKind?]()) == nil)
  }

  @Test(arguments: [
    (SessionStatusKind.approval, StatusTone.attention), (.waiting, .attention),
    (.working, .working), (.idle, .idle), (.held, .idle), (.stopped, .paused), (.paused, .paused), (.starting, .starting),
    (.failed, .failure), (.exited, .ended), (.unknown, .ended), (.elsewhere, .dormant),
    (.inactive, .dormant),
  ])
  func theColourTable(kind: SessionStatusKind, tone: StatusTone) {
    #expect(kind.tone == tone)
  }

  /// An fx-macroharness agent summary's state and activity (moved from fx-isoscope).
  @Test(arguments: [
    ("approval", "approval", SessionStatusKind.approval),
    ("waiting", "question", .waiting),
    ("approval", nil, .approval),  // the gate said it before any title
    ("idle", "idle", .idle),
    ("idle", nil, .idle),  // an open prompt before any title (fx-macroharness 0.7.1)
    ("working", "working", .working),  // the states after fx-macroharness 0.7.1
    ("working", nil, .working),
    ("paused", "away", .paused),
    ("paused", nil, .paused),
    ("running", "working", .unknown),  // fx-macroharness 0.7.0's word, no longer read
    ("running", nil, .starting),
    ("limited", "idle", .limited),  // fx-microprotocol 6.6.0: a usage limit stopped it
    ("limited", nil, .limited),  // not unknown, and not starting
    ("limited-ish", "idle", .unknown),  // a later state word still reads as unknown
    (nil, nil, .starting),  // MICA starting up (fx-macroharness 0.7.2: no state yet)
    (nil, "dreaming", .unknown),
  ] as [(String?, String?, SessionStatusKind)])
  func aHarnessAgentReadsAsTheMacReadsMICA(
    state: String?, activity: String?, status: SessionStatusKind
  ) {
    #expect(SessionStatusKind(harnessState: state, activity: activity) == status)
  }

  // MARK: Exits (v1.30.24)

  @Test(arguments: [
    (0 as Int?, SessionStatusKind.exited, "Exited"),
    (1, .failed, "Exited (1)"),
    (-1, .failed, "Exited (-1)"),
    (nil, .failed, "Ended"),
  ])
  func onlyExitZeroIsClean(code: Int?, kind: SessionStatusKind, label: String) {
    #expect(SessionStatusKind(exitCode: code) == kind)
    #expect(SessionStatusKind.exitLabel(code: code) == label)
  }

  @Test func aFailedExitIsRedAndACleanOneIsNot() {
    #expect(SessionStatusKind(exitCode: 2).tone == .failure)
    #expect(SessionStatusKind(exitCode: nil).tone == .failure)
    #expect(SessionStatusKind(exitCode: 0).tone == .ended)
  }
}
