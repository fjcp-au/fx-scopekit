import Foundation
import MacroHarness
import Testing

/// The audit trail (UX wave 3, arch's `docs/audit-trail-design.md`): the chain's `seen` and
/// `unseen`, the `audit-notified` and `audit-seen` inputs and frames, what is notable, the
/// presets, and `AuditTrailRows`, the one folding of the entries into rows.

private func chainJSON(seen: Int? = nil, unseen: Int? = nil) -> String {
  var parts = ["\"ok\":true", "\"head\":{\"seq\":9,\"hash\":\"h9\",\"at\":\"2026-11-23 22:00:00+08:00\"}"]
  if let seen { parts.append("\"seen\":\(seen)") }
  if let unseen { parts.append("\"unseen\":\(unseen)") }
  return "{" + parts.joined(separator: ",") + "}"
}

private func decode(_ payload: String) -> HarnessAuditEvent? { HarnessAuditEvent(payload: payload) }

@Suite struct AuditTrailWireTests {
  @Test func aChainWithoutSeenReadsAsNothingMarked() throws {
    guard case .snapshot(let chain)? = decode("{\"type\":\"audit\",\"chain\":\(chainJSON())}") else {
      Issue.record("not a snapshot")
      return
    }
    #expect(chain.seen == 0 && chain.unseen == 0)
  }

  @Test func aChainWithSeenCarriesTheMarkAndTheBadge() {
    guard case .snapshot(let chain)? = decode(
      "{\"type\":\"audit\",\"chain\":\(chainJSON(seen: 7, unseen: 3))}")
    else {
      Issue.record("not a snapshot")
      return
    }
    #expect(chain.seen == 7 && chain.unseen == 3)
  }

  @Test func aMarkOfZeroIsZero() {
    guard case .snapshot(let chain)? = decode(
      "{\"type\":\"audit\",\"chain\":\(chainJSON(seen: 0, unseen: 0))}")
    else {
      Issue.record("not a snapshot")
      return
    }
    #expect(chain.seen == 0)
  }

  @Test func everyFrameCarriesTheBadge() {
    let chain = chainJSON(seen: 4, unseen: 2)
    let frames = [
      "{\"type\":\"audit-page\",\"entries\":[],\"chain\":\(chain)}",
      "{\"type\":\"audit-appended\",\"entries\":[],\"chain\":\(chain)}",
      "{\"type\":\"audit-hashes\",\"hashes\":[],\"chain\":\(chain)}",
      "{\"type\":\"audit-seen\",\"chain\":\(chain)}",
    ]
    for frame in frames {
      #expect(decode(frame)?.chain?.unseen == 2, "\(frame)")
    }
  }

  @Test func anAuditSeenFrameDecodesWithItsChain() {
    let frame = decode("{\"type\":\"audit-seen\",\"chain\":\(chainJSON(seen: 9, unseen: 0))}")
    guard case .seen(let chain)? = frame else {
      Issue.record("not a seen frame: \(String(describing: frame))")
      return
    }
    #expect(chain.seen == 9 && chain.unseen == 0)
    #expect(
      decode("{\"type\":\"audit-seen\"}") == .unknown(type: "audit-seen"), "no chain, no frame")
  }

  @Test func aBareAppendedFrameHasNoEntriesAndANewChain() {
    // maha sends it when a notable entry lands that the watcher's filter doesn't match.
    let bare = "{\"type\":\"audit-appended\",\"chain\":\(chainJSON(seen: 1, unseen: 5))}"
    guard case .appended(let entries, let chain)? = decode(bare) else {
      Issue.record("not an appended frame")
      return
    }
    #expect(entries.isEmpty && chain.unseen == 5)
  }

  @Test func theNewRefusalKindsAreKnown() {
    #expect(
      decode("{\"type\":\"audit-error\",\"kind\":\"notified\",\"detail\":\"over the rate cap\"}")
        == .refused(kind: .notified, detail: "over the rate cap"))
    #expect(
      decode("{\"type\":\"audit-error\",\"kind\":\"seen\",\"detail\":\"\"}")
        == .refused(kind: .seen, detail: ""))
  }

  private func object(_ payload: String) throws -> NSDictionary {
    try #require(try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? NSDictionary)
  }

  @Test func theSeenInputIsWrittenAsTheDesignShowsIt() throws {
    #expect(
      try object(HarnessAuditInput.seen(seq: 41).payload)
        == object(#"{"type":"audit-seen","seq":41}"#))
  }

  @Test func aNotifiedInputNamesASessionOrALocation() throws {
    let ask = AuditNotified(
      target: .session("s3"), what: .ask, ask: "12", title: "Approve git-push?",
      body: "arch/engineer wants to run git-push", shownAt: "2026-11-23 22:04:10+11:00")
    #expect(
      try object(HarnessAuditInput.notified(ask).payload)
        == object(
          #"{"type":"audit-notified","session":"s3","what":"ask","ask":"12","title":"Approve git-push?","body":"arch/engineer wants to run git-push","shown_at":"2026-11-23 22:04:10+11:00"}"#
        ))
    let mail = AuditNotified(target: .location("/x/fx-agents-arch"), what: .mail, title: "Mail waiting")
    #expect(
      try object(HarnessAuditInput.notified(mail).payload)
        == object(
          #"{"type":"audit-notified","location":"/x/fx-agents-arch","what":"mail","title":"Mail waiting","body":""}"#
        ))
    let note = AuditNotified(target: .session("s3"), what: .notAnswered, ask: "12", title: "Couldn't answer")
    #expect(try object(HarnessAuditInput.notified(note).payload)["what"] as? String == "not-answered")
    let held = AuditNotified(target: .session("s9"), what: .held, ask: "held", title: "Held")
    #expect(try object(HarnessAuditInput.notified(held).payload)["what"] as? String == "held")
  }
}

#if canImport(Observation)
  @MainActor @Suite struct AuditTrailSessionTests {
    private final class Sent { var payloads: [String] = [] }

    private func makeSession(connected: Bool = true) -> (AuditSession, Sent) {
      let sent = Sent()
      let session = AuditSession(pageSize: 50)
      if connected { session.connect { sent.payloads.append($0) } }
      return (session, sent)
    }

    private func snapshot(_ chain: String) -> String { "{\"type\":\"audit\",\"chain\":\(chain)}" }

    private let notified = AuditNotified(target: .session("s1"), what: .ask, ask: "1", title: "t")

    @Test func aChainWithoutTheMarkStillTakesReports() {
      let (session, sent) = makeSession()
      session.receive(payload: snapshot(chainJSON()))
      #expect(session.report(notified))
      #expect(session.markSeen(upTo: 5))
      #expect(sent.payloads.count == 2)
    }

    @Test func aHarnessWithTheMarkTakesReports() {
      let (session, sent) = makeSession()
      session.receive(payload: snapshot(chainJSON(seen: 2, unseen: 4)))
      #expect(session.seen == 2 && session.unseen == 4)
      #expect(session.report(notified))
      #expect(sent.payloads == [HarnessAuditInput.notified(notified).payload])
    }

    @Test func aReportIsDroppedWhileNotConnected() {
      let (session, sent) = makeSession(connected: false)
      session.receive(payload: snapshot(chainJSON(seen: 0, unseen: 0)))
      #expect(!session.report(notified))
      #expect(sent.payloads.isEmpty)
    }

    @Test func theMarkOnlyMovesUp() {
      let (session, sent) = makeSession()
      session.receive(payload: snapshot(chainJSON(seen: 5, unseen: 1)))
      #expect(!session.markSeen(upTo: 5) && !session.markSeen(upTo: 3))
      #expect(session.markSeen(upTo: 9))
      #expect(sent.payloads == [HarnessAuditInput.seen(seq: 9).payload])
    }

    @Test func openingTheTrailMarksTheNewestEntryHeld() {
      let (session, sent) = makeSession()
      session.receive(payload: snapshot(chainJSON(seen: 1, unseen: 2)))
      #expect(!session.markNewestSeen(), "nothing held yet")
      session.show(AuditFilter())
      sent.payloads.removeAll()
      let entry = { (seq: Int) in
        "{\"v\":1,\"seq\":\(seq),\"at\":\"2026-11-23 22:00:00+08:00\",\"kind\":\"mail\"}"
      }
      session.receive(
        payload:
          "{\"type\":\"audit-page\",\"entries\":[\(entry(8)),\(entry(7))],\"chain\":\(chainJSON(seen: 1, unseen: 2))}"
      )
      #expect(session.markNewestSeen())
      #expect(sent.payloads == [HarnessAuditInput.seen(seq: 8).payload])
    }

    @Test func anAuditSeenFrameMovesTheBadgeForEveryWatcher() {
      let (session, _) = makeSession()
      session.receive(payload: snapshot(chainJSON(seen: 1, unseen: 3)))
      #expect(session.unseen == 3)
      #expect(
        session.receive(
          payload: "{\"type\":\"audit-seen\",\"chain\":\(chainJSON(seen: 9, unseen: 0))}"))
      #expect(session.seen == 9 && session.unseen == 0)
    }

    @Test func aBareAppendedFrameUpdatesTheBadgeWithoutEntries() {
      let (session, _) = makeSession()
      session.receive(payload: snapshot(chainJSON(seen: 1, unseen: 0)))
      #expect(
        session.receive(
          payload: "{\"type\":\"audit-appended\",\"entries\":[],\"chain\":\(chainJSON(seen: 1, unseen: 1))}"
        ))
      #expect(session.unseen == 1 && session.entries.isEmpty)
    }

    @Test func aRefusedReportIsKeptApartFromTheTrailsOwnRefusal() {
      let (session, _) = makeSession()
      session.receive(payload: snapshot(chainJSON(seen: 1, unseen: 0)))
      session.receive(payload: "{\"type\":\"audit-error\",\"kind\":\"notified\",\"detail\":\"no such session\"}")
      #expect(session.reportRefusal == AuditRefusal(kind: .notified, detail: "no such session"))
      #expect(session.refusal == nil, "the trail shows nothing of it")
      session.receive(payload: "{\"type\":\"audit-error\",\"kind\":\"seen\",\"detail\":\"\"}")
      #expect(session.reportRefusal?.kind == .seen && session.refusal == nil)
      session.reset()
      #expect(session.reportRefusal == nil)
    }

    @Test func aRefusedReportDoesNotDisturbAQueryWait() {
      let (session, _) = makeSession()
      session.receive(payload: snapshot(chainJSON(seen: 1, unseen: 0)))
      session.show(AuditFilter())
      #expect(session.isLoading)
      session.receive(payload: "{\"type\":\"audit-error\",\"kind\":\"notified\",\"detail\":\"x\"}")
      #expect(session.isLoading, "the query is still out")
    }
  }
#endif

// MARK: Entries

private func entry(
  _ seq: Int, _ kind: String, at: String = "2026-11-23 22:00:00+08:00",
  agent: String? = "arch/engineer", conversation: String? = "c1",
  _ fields: [String: AuditValue] = [:]
) -> AuditEntry {
  AuditEntry(
    seq: seq, at: at, kind: kind, agent: agent, conversation: conversation,
    microspace: "/x/fx-agents-arch", host: "h", fields: fields)
}

private func asked(
  _ seq: Int, ask: String = "7", kind: String = "approval", callID: String? = nil,
  conversation: String? = "c1", pushed: Int = 1, onScreen: Bool = false
) -> AuditEntry {
  var fields: [String: AuditValue] = [
    "event": .string("asked"), "ask": .string(ask), "ask_kind": .string(kind),
    "session_kind": .string(kind == "held" ? "mover" : "agent"),
    "subject": .string("git-push"), "text": .string("Approve git-push?"),
    "category": .string("approval"), "pushed": .int(pushed), "on_screen": .bool(onScreen),
  ]
  if let callID { fields["call_id"] = .string(callID) }
  return entry(seq, "notification", conversation: conversation, fields)
}

private func notification(
  _ seq: Int, _ event: String, ask: String? = "7", conversation: String? = "c1",
  _ more: [String: AuditValue] = [:]
) -> AuditEntry {
  var fields: [String: AuditValue] = ["event": .string(event)]
  if let ask { fields["ask"] = .string(ask) }
  for (key, value) in more { fields[key] = value }
  return entry(seq, "notification", conversation: conversation, fields)
}

private func approval(
  _ seq: Int, ask: String? = "7", answer: String = "approved", via: String = "notification",
  callID: String? = nil, subject: String = "git-push", at: String = "2026-11-23 22:00:00+08:00",
  choice: String? = nil
) -> AuditEntry {
  var fields: [String: AuditValue] = [
    "subject": .string(subject), "answer": .string(answer), "via": .string(via),
  ]
  if let ask { fields["ask"] = .string(ask) }
  if let callID { fields["call_id"] = .string(callID) }
  if let choice { fields["choice"] = .string(choice) }
  return entry(seq, "approval", at: at, fields)
}

private func ended(
  _ seq: Int, ask: String = "7", outcome: String = "answered", where place: String? = "phone",
  waitedMs: Int? = 120_000
) -> AuditEntry {
  var more: [String: AuditValue] = ["ask_kind": .string("approval"), "outcome": .string(outcome)]
  if let place { more["where"] = .string(place) }
  if let waitedMs { more["waited_ms"] = .int(waitedMs) }
  return notification(seq, "ended", ask: ask, more)
}

private func toolCall(
  _ seq: Int, id: String, tool: String = "git-push", category: String? = nil,
  at: String = "2026-11-23 22:00:05+08:00", durationMs: Int = 100, conversation: String? = "c1"
) -> AuditEntry {
  var fields: [String: AuditValue] = [
    "tool": .string(tool), "call_id": .string(id), "outcome": .string("ok"),
    "duration_ms": .int(durationMs),
  ]
  if let category { fields["category"] = .string(category) }
  return entry(seq, "tool-call", at: at, conversation: conversation, fields)
}

// MARK: What is notable

@Suite struct AuditNotableTests {
  @Test func everyScriptRunIsNotable() {
    #expect(entry(1, "script-run", ["script": .string("x")]).isNotable)
  }

  @Test func aToolCallIsNotableOnlyForAReleaseOrAnInstall() {
    #expect(toolCall(1, id: "a", category: "release").isNotable)
    #expect(toolCall(2, id: "b", category: "install").isNotable)
    #expect(!toolCall(3, id: "c", category: "commit").isNotable)
    #expect(!toolCall(4, id: "d", category: "push").isNotable)
    #expect(!toolCall(5, id: "e").isNotable)
  }

  @Test func anAgentStartedByAnotherAgentIsNotable() {
    #expect(
      entry(1, "agent", ["event": .string("started"), "by": .string("arch/manager")]).isNotable)
    #expect(!entry(2, "agent", ["event": .string("started")]).isNotable, "started by the human")
    #expect(!entry(3, "agent", ["event": .string("started"), "by": .string("")]).isNotable)
    #expect(!entry(4, "agent", ["event": .string("stopped"), "by": .string("x")]).isNotable)
    #expect(!entry(5, "agent", ["event": .string("resumed")]).isNotable)
  }

  @Test func aResumeQueueIsNotableButAHarnessStartIsNot() {
    #expect(entry(1, "harness", ["event": .string("resume-queue")]).isNotable)
    #expect(!entry(2, "harness", ["event": .string("started")]).isNotable)
  }

  @Test func aMailIsNotableOnlyWhenItIsTheFirstFromAnotherThanTheStarter() {
    #expect(entry(1, "mail", ["first_from_other": .bool(true)]).isNotable)
    #expect(!entry(2, "mail", ["first_from_other": .bool(false)]).isNotable)
    #expect(!entry(3, "mail", ["subject": .string("hi")]).isNotable)
  }

  @Test func anAuditBreakIsNotableButATrimIsNot() {
    #expect(entry(1, "audit", ["event": .string("break")]).isNotable)
    #expect(!entry(2, "audit", ["event": .string("trimmed")]).isNotable)
    #expect(!entry(3, "audit", ["event": .string("dropped")]).isNotable)
  }

  @Test func theOtherKindsAreNeverNotable() {
    #expect(!approval(1).isNotable)
    #expect(!asked(2).isNotable)
    #expect(!notification(3, "shown").isNotable)
    #expect(!entry(4, "future-kind").isNotable)
  }
}

// MARK: Presets

@Suite struct AuditPresetTests {
  @Test func eachPresetSetsTheExistingFilter() {
    #expect(AuditPreset.all.filter == AuditFilter() && AuditPreset.all.filter.isEmpty)
    #expect(AuditPreset.notifications.filter == AuditFilter(kinds: ["notification"]))
    #expect(AuditPreset.agents.filter == AuditFilter(kinds: ["agent", "harness"]))
    #expect(AuditPreset.mail.filter == AuditFilter(kinds: ["mail"]))
    #expect(AuditPreset.nanoagents.filter == AuditFilter(kinds: ["nano"]))
    #expect(AuditPreset.releasesAndInstalls.filter == AuditFilter(notable: true))
  }

  @Test func theBarShowsThePresetsInOrderWithTheirWords() {
    #expect(
      AuditPreset.allCases.map(\.title)
        == [
          "Actions", "All", "Security", "Notifications", "Releases and installs", "Agents", "Mail",
          "Nanoagents",
        ])
  }

  @Test func theActivePresetIsTheOneWhoseFilterIsSet() {
    for preset in AuditPreset.allCases {
      #expect(AuditPreset.matching(preset.filter) == preset)
    }
    #expect(AuditPreset.matching(AuditFilter(kinds: ["mail"], text: "x")) == nil)
  }

  @Test func releasesAndInstallsIsTheBadgesSet() {
    #expect(AuditPreset.releasesAndInstalls.filter == AuditFilter(notable: true))
    let notable = AuditPreset.releasesAndInstalls.filter
    #expect(notable.kinds.isEmpty && notable.categories.isEmpty)
  }

  @Test func eitherFormOfAPresetIsRecognised() {
    #expect(AuditPreset.matching(AuditFilter(notable: true)) == .releasesAndInstalls)
    #expect(AuditPreset.matching(AuditPreset.releasesAndInstalls.filter) == .releasesAndInstalls)
    #expect(AuditPreset.matching(AuditFilter(kinds: ["mail"], notable: true)) == nil)
  }

  @Test func theNotableFilterIsSentOnlyWhenTrue() throws {
    func filter(_ payload: String) throws -> NSDictionary {
      let object = try #require(
        try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? NSDictionary)
      return try #require(object["filter"] as? NSDictionary)
    }
    let on = HarnessAuditInput.query(filter: AuditFilter(notable: true)).payload
    #expect(try filter(on) == ["notable": true])
    let follow = HarnessAuditInput.follow(filter: AuditFilter(kinds: ["mail"], notable: true)).payload
    #expect(try filter(follow) == ["kinds": ["mail"], "notable": true])
    #expect(try filter(HarnessAuditInput.query(filter: AuditFilter()).payload).count == 0)
    #expect(!HarnessAuditInput.query(filter: AuditFilter(notable: false)).payload.contains("notable"))
    #expect(!AuditFilter(notable: true).isEmpty)
  }

  @Test func theKindsTheFilterListsIncludeTheNewOnes() {
    #expect(AuditKind.known.contains("notification") && AuditKind.known.contains("harness"))
    #expect(AuditKind.known.contains("tool-call") && AuditKind.known.contains("audit"))
    #expect(AuditKind.known.contains("nano"))
  }
}

// MARK: The folding

@Suite struct AuditTrailRowsTests {
  private func rows(_ entries: [AuditEntry]) -> [AuditTrailRow] { AuditTrailRows.rows(entries) }

  @Test func aNotificationFoldsItsEntriesApprovalAndToolCall() throws {
    let entries = [
      asked(1, callID: "call9"),
      notification(2, "shown", ["what": .string("ask"), "client": .string("phone"), "title": .string("Approve?")]),
      notification(3, "dismissed", ["client": .string("phone")]),
      approval(4, callID: "call9"),
      ended(5),
      toolCall(6, id: "call9"),
    ]
    let result = rows(entries.shuffled())
    #expect(result.map(\.id) == [6, 1], "newest first; the folded entries have no row of their own")
    let call = result[0]
    #expect(call.entry.kind == "tool-call" && call.notifiedBy == 1, "the bell")
    #expect(call.approvals.map(\.seq) == [4], "the call keeps its approval as well")
    let row = result[1]
    let note = try #require(row.notification)
    #expect(row.entry.seq == 1 && note.asked?.seq == 1)
    #expect(note.shown.map(\.seq) == [2] && note.dismissed.map(\.seq) == [3])
    #expect(note.approvals.map(\.seq) == [4] && note.ended?.seq == 5)
    #expect(note.toolCall == 6)
    #expect(note.entries.map(\.seq) == [1, 2, 3, 4, 5])
    #expect(note.outcome.text == "Dismissed, then approved on the iPhone · 2m")
  }

  @Test func theOutcomeNamesWhoAnsweredWhereAndHowLong() {
    func text(_ more: [AuditEntry]) -> String? {
      rows([asked(1)] + more).first?.notification?.outcome.text
    }
    #expect(text([approval(2), ended(3)]) == "Approved on the iPhone · 2m")
    #expect(
      text([approval(2, answer: "declined", via: "mac-transcript"), ended(3, where: "mac", waitedMs: nil)])
        == "Declined on the Mac")
    #expect(text([ended(3, where: "mac", waitedMs: 45_000)]) == "Answered on the Mac · 45s")
    #expect(text([ended(3, where: "mac", waitedMs: 3_900_000)]) == "Answered on the Mac · 1h 5m")
    #expect(
      text([approval(2, via: "terminal"), ended(3, where: nil, waitedMs: nil)])
        == "Approved in the terminal")
    #expect(text([approval(2, via: "pass")]) == "Approved", "an approval with no ended yet")
  }

  @Test func aChoiceNamesItsLabel() {
    func text(_ choice: String?, answer: String = "approved") -> String? {
      rows([asked(1), approval(2, answer: answer, choice: choice), ended(3)]).first?.notification?
        .outcome.text
    }
    #expect(text("yes") == "Answered Yes on the iPhone · 2m")
    #expect(text("no") == "Answered No on the iPhone · 2m")
    #expect(text("cancel", answer: "declined") == "Answered Cancel on the iPhone · 2m")
    #expect(text("send") == "Answered Send on the iPhone · 2m")
    #expect(text(nil) == "Approved on the iPhone · 2m", "no choice reads as before")
  }

  @Test func aDismissalThenAChoiceSaysBoth() {
    let dismissed = notification(2, "dismissed", ask: "7", [:])
    let text = rows([asked(1), dismissed, approval(3, choice: "no"), ended(4)])
      .first?.notification?.outcome.text
    #expect(text == "Dismissed, then answered no on the iPhone · 2m")
  }

  @Test func anAskWithNoAnswerWasNotAnsweredOrIsWaiting() {
    func outcome(_ more: [AuditEntry]) -> AuditNotificationOutcome? {
      rows([asked(1)] + more).first?.notification?.outcome
    }
    #expect(outcome([])?.state == .waiting && outcome([])?.text == "Waiting")
    #expect(
      outcome([ended(2, outcome: "withdrawn", where: nil, waitedMs: 5000)])?.text == "Not answered")
    #expect(outcome([notification(2, "dismissed")])?.text == "Dismissed, waiting")
    #expect(
      outcome([notification(2, "dismissed"), ended(3, outcome: "withdrawn", where: nil)])?.text
        == "Dismissed, not answered")
  }

  @Test func aStopIsAnAnswerBecauseItIsADeclinedApproval() {
    let note = rows([asked(1), approval(2, answer: "declined", via: "terminal"), ended(3, where: nil)])
      .first?.notification
    #expect(note?.outcome.state == .answered && note?.outcome.answer == .declined)
  }

  @Test func aQuestionAnsweredHasNoApprovalToJoin() {
    let note = rows([asked(1, ask: "8", kind: "question"), ended(2, ask: "8", where: "phone", waitedMs: 60_000)])
      .first?.notification
    #expect(note?.outcome.text == "Answered on the iPhone · 1m")
    #expect(note?.askKind == "question" && note?.headline == "Question: git-push")
  }

  @Test func theHeadlineAndDetailComeFromTheAsk() {
    let note = rows([asked(1)]).first?.notification
    #expect(note?.headline == "Approval: git-push" && note?.detail == "Approve git-push?")
  }

  @Test func whereItWasShownIsListed() {
    func lines(_ entries: [AuditEntry]) -> [String] { rows(entries).first?.notification?.deliveries ?? [] }
    #expect(lines([asked(1, pushed: 2)]) == ["Pushed to 2 phones"])
    #expect(lines([asked(1, pushed: 1)]) == ["Pushed to 1 phone"])
    #expect(lines([asked(1, pushed: 0, onScreen: true)]) == ["On screen, not notified"])
    #expect(lines([asked(1, pushed: 0)]) == ["Not pushed"])
    #expect(
      lines([
        asked(1, pushed: 0),
        notification(2, "shown", ["client": .string("mac"), "what": .string("ask")]),
        notification(3, "push-failed", ["why": .string("BadDeviceToken"), "gone": .bool(true)]),
      ]) == ["Not pushed", "Shown on the Mac", "Push failed: BadDeviceToken (device gone)"])
  }

  @Test func askedOnScreenIsFlaggedForTheRow() {
    #expect(rows([asked(1, pushed: 0, onScreen: true)]).first?.notification?.wasOnScreen == true)
    #expect(rows([asked(1, pushed: 1)]).first?.notification?.wasOnScreen == false)
  }

  @Test func aShownMailNoteIsARowOfItsOwn() throws {
    let result = rows([
      entry(1, "mail", ["subject": .string("hi")]),
      entry(
        2, "notification", conversation: nil,
        [
          "event": .string("shown"), "what": .string("mail"), "title": .string("Mail waiting"),
          "body": .string("2 messages"), "client": .string("mac"),
        ]),
    ])
    #expect(result.map(\.id) == [2, 1])
    let note = try #require(result[0].notification)
    #expect(note.asked == nil && note.headline == "Mail waiting" && note.detail == "2 messages")
    #expect(note.outcome.state == .none && note.outcome.text == "")
  }

  @Test func twoAsksWithTheSameSerialInAnotherConversationAreNotMerged() {
    let result = rows([
      asked(1, ask: "7", conversation: "c1"), asked(2, ask: "7", conversation: "c2"),
      ended(3, ask: "7"),
    ])
    #expect(result.map(\.id) == [2, 1])
    #expect(
      result.map { $0.notification?.ended != nil } == [false, true],
      "the ended is c1's (the default conversation), so it joins the first")
  }

  @Test func anOrphanEndedWhoseAskedWasTrimmedIsARowOfItsOwn() throws {
    let result = rows([
      ended(5, ask: "3", outcome: "withdrawn", where: nil),
      notification(4, "dismissed", ask: "3"),
      toolCall(6, id: "z"),
    ])
    #expect(result.map(\.id) == [6, 4], "the oldest entry of the ask anchors it")
    let note = try #require(result[1].notification)
    #expect(note.asked == nil && note.ended?.seq == 5 && note.dismissed.map(\.seq) == [4])
    #expect(note.outcome.text == "Dismissed, not answered")
    #expect(note.headline == "Notification")
  }

  @Test func anEndedAloneStandsAsAnOutcomeWithNoAsk() {
    let result = rows([ended(5, ask: "3", where: "mac", waitedMs: nil)])
    #expect(result.count == 1)
    #expect(result[0].notification?.outcome.text == "Answered on the Mac")
  }

  @Test func macromailsHeldAskRecursAndEachRoundIsItsOwnRow() {
    func held(_ seq: Int) -> AuditEntry {
      entry(
        seq, "notification", conversation: nil,
        [
          "event": .string("asked"), "ask": .string("held"), "ask_kind": .string("held"),
          "session_kind": .string("mover"), "pushed": .int(1), "on_screen": .bool(false),
        ])
    }
    func heldEnded(_ seq: Int, outcome: String) -> AuditEntry {
      entry(
        seq, "notification", conversation: nil,
        [
          "event": .string("ended"), "ask": .string("held"), "ask_kind": .string("held"),
          "session_kind": .string("mover"), "outcome": .string(outcome),
        ])
    }
    let result = rows([held(1), heldEnded(2, outcome: "withdrawn"), held(3), heldEnded(4, outcome: "answered")])
    #expect(result.map(\.id) == [3, 1])
    #expect(result[0].notification?.outcome.state == .answered)
    #expect(result[1].notification?.outcome.state == .notAnswered)
    #expect(result[0].notification?.headline == "Mail held")
  }

  @Test func anApprovalWithAnAskNotHeldStaysItsOwnRowUnlessItsCallIsHeld() {
    let alone = rows([approval(2, callID: "gone")])
    #expect(alone.map(\.id) == [2] && alone[0].notification == nil)
    let joined = rows([approval(2, ask: nil, callID: "here"), toolCall(3, id: "here")])
    #expect(joined.map(\.id) == [3] && joined[0].approvals.map(\.seq) == [2])
  }

  @Test func anApprovalWithACallIDNeverGuessesAnotherCall() {
    // Its own call isn't held; the next call of the same tool in the conversation is not it.
    let result = rows([
      approval(2, ask: nil, callID: "gone", at: "2026-11-23 22:00:05+08:00"),
      toolCall(3, id: "other"),
    ])
    #expect(result.map(\.id) == [3, 2])
    #expect(result[0].approvals.isEmpty)
  }

  @Test func anApprovalWithNoCallIDFoldsUnderTheNextCallOfItsToolWhoseSpanHoldsItsTime() {
    let inside = rows([
      approval(2, ask: nil, at: "2026-11-23 22:00:04+08:00"), toolCall(3, id: "a"),
    ])
    #expect(inside.map(\.id) == [3] && inside[0].approvals.map(\.seq) == [2])
    let wrongTool = rows([
      approval(2, ask: nil, subject: "git-commit", at: "2026-11-23 22:00:04+08:00"),
      toolCall(3, id: "a"),
    ])
    #expect(wrongTool.map(\.id) == [3, 2])
    let late = rows([
      approval(2, ask: nil, at: "2026-11-23 20:00:00+08:00"), toolCall(3, id: "a"),
    ])
    #expect(late.map(\.id) == [3, 2], "an orphan approval never folds onto a call made much later")
    let otherConversation = rows([
      approval(2, ask: nil, at: "2026-11-23 22:00:04+08:00"), toolCall(3, id: "a", conversation: "c2"),
    ])
    #expect(otherConversation.map(\.id) == [3, 2])
  }

  @Test func theToolNamesIgnoreAnMCPPrefix() {
    let result = rows([
      approval(2, ask: nil, subject: "mcp__mica__git-push", at: "2026-11-23 22:00:04+08:00"),
      toolCall(3, id: "a", tool: "git-push"),
    ])
    #expect(result.map(\.id) == [3])
    #expect(AuditTrailRows.normalised("mcp__mica__git-push") == "git-push")
    #expect(AuditTrailRows.normalised("git-push") == "git-push")
  }

  @Test func aScriptRunFoldsUnderItsToolCallByCallID() {
    let result = rows([
      toolCall(1, id: "a", tool: "run-reported-script"),
      entry(2, "script-run", ["script": .string("x"), "call_id": .string("a")]),
    ])
    #expect(result.map(\.id) == [1] && result[0].scriptRuns.map(\.seq) == [2])
  }

  @Test func aScriptRunWhoseCallIsNotHeldIsARowOfItsOwn() {
    let result = rows([entry(2, "script-run", ["script": .string("x"), "call_id": .string("a")])])
    #expect(result.map(\.id) == [2])
  }

  @Test func aScriptRunWithoutARunIDFoldsLikeOneWith() throws {
    let url = try #require(
      Bundle.module.url(forResource: "audit-trail", withExtension: "jsonl", subdirectory: "Fixtures"))
    let lines = try String(contentsOf: url, encoding: .utf8)
      .split(separator: "\n").map(String.init)
    let frame =
      "{\"type\":\"audit-appended\",\"entries\":[\(lines.joined(separator: ","))],\"chain\":{\"ok\":true}}"
    guard case .appended(let entries, _)? = HarnessAuditEvent(payload: frame) else {
      Issue.record("the fixture did not decode")
      return
    }
    #expect(entries.count == 4)
    let withRunID = entries.first { $0.seq == 2 }
    let without = entries.first { $0.seq == 4 }
    #expect(withRunID?.fields["run_id"] != nil && without?.fields["run_id"] == nil)
    let result = rows(entries)
    #expect(result.map(\.id) == [3, 1])
    #expect(result.map { $0.scriptRuns.map(\.seq) } == [[4], [2]])
    #expect(result.map { $0.mismatch == nil } == [true, true])
    #expect(entries.filter(\.isNotable).count == 4, "the two releases and the two script runs")
  }

  @Test func aScriptRunRecordedInAnotherConversationIsFoldedAndFlagged() {
    let result = rows([
      toolCall(1, id: "a", tool: "run-reported-script"),
      entry(
        2, "script-run", conversation: "c9", ["script": .string("x"), "call_id": .string("a")]),
    ])
    #expect(result.map(\.id) == [1])
    #expect(result[0].mismatch?.contains("another conversation") == true)
  }

  @Test func aScriptRunOfAnotherScriptThanTheCallRanIsFlagged() {
    let call = AuditEntry(
      seq: 1, at: "2026-11-23 22:00:00+08:00", kind: "tool-call", conversation: "c1",
      fields: [
        "tool": .string("mcp__mica__run-reported-script"), "call_id": .string("a"),
        "args": .object(["name": .string("release-ipa")]),
      ])
    let result = rows([
      call, entry(2, "script-run", ["script": .string("other"), "call_id": .string("a")]),
    ])
    #expect(result[0].mismatch?.contains("not “release-ipa”") == true)
    let same = rows([call, entry(2, "script-run", ["script": .string("release-ipa"), "call_id": .string("a")])])
    #expect(same[0].mismatch == nil)
  }

  @Test func aScriptsOwnToolIsTheScriptItself() {
    let call = toolCall(1, id: "a", tool: "mcp__mica__release-ipa-unsandboxed")
    #expect(AuditTrailRows.scriptName(of: call) == "release-ipa")
  }

  @Test func theResumeQueueRowCarriesWhatItDid() throws {
    let queue = entry(
      1, "harness", agent: nil, conversation: nil,
      [
        "event": .string("resume-queue"), "mode": .string("all"),
        "resumed": .array([.string("arch/comms"), .string("macs/engineer")]),
        "held": .array([
          .object(["agent": .string("isos/engineer"), "reason": .string("busy"), "detail": .string("turn running")])
        ]),
        "skipped": .array([]),
        "failed": .array([
          .object(["agent": .string("mito/engineer"), "reason": .string("gone"), "detail": .string("")])
        ]),
      ])
    let row = try #require(rows([queue]).first)
    let report = try #require(row.resumeQueue)
    #expect(report.headline == "Resumed 2 agents after a relaunch" && report.mode == "all")
    #expect(report.resumed == ["arch/comms", "macs/engineer"])
    #expect(report.held == [.init(agent: "isos/engineer", reason: "busy", detail: "turn running")])
    #expect(report.skipped.isEmpty && report.failed.map(\.agent) == ["mito/engineer"])
    #expect(report.hasProblems)
    #expect(row.notification == nil)
  }

  @Test func theResumeQueueHeadlineCountsOne() throws {
    func headline(_ resumed: [AuditValue]) -> String? {
      let queue = entry(1, "harness", ["event": .string("resume-queue"), "resumed": .array(resumed)])
      return rows([queue]).first?.resumeQueue?.headline
    }
    #expect(headline([.string("a/b")]) == "Resumed 1 agent after a relaunch")
    #expect(headline([]) == "Resumed no agents after a relaunch")
  }

  @Test func aHarnessStartIsAPlainRow() {
    let started = entry(1, "harness", ["event": .string("started"), "version": .string("1.2.3")])
    let row = rows([started]).first
    #expect(row?.resumeQueue == nil && row?.notification == nil)
  }

  @Test func plainEntriesAreRowsOfTheirOwnNewestFirst() {
    let result = rows([entry(1, "mail"), entry(3, "agent"), entry(2, "audit")])
    #expect(result.map(\.id) == [3, 2, 1])
  }

  @Test func anUnknownNotificationEventIsKeptWithItsAsk() throws {
    let result = rows([asked(1), notification(2, "future-event")])
    #expect(result.map(\.id) == [1])
    #expect(try #require(result[0].notification).others.map(\.seq) == [2])
  }

  @Test func aToolCallWithoutANotificationHasNoBell() {
    #expect(rows([toolCall(1, id: "a")])[0].notifiedBy == nil)
  }

  @Test func anIntegerAskIsReadAsItsText() {
    let numeric = entry(1, "notification", ["event": .string("asked"), "ask": .int(12)])
    #expect(numeric.ask == "12")
    #expect(entry(2, "notification", ["ask": .string("")]).ask == nil)
  }

  @Test func anApprovalJoinsItsCallWithinItsConversationOnly() {
    // The same call id in another conversation is another call.
    let result = rows([
      approval(2, ask: nil, callID: "x"), toolCall(3, id: "x", conversation: "other"),
    ])
    #expect(result.map(\.id) == [3, 2])
    #expect(result[0].approvals.isEmpty)
    let right = rows([
      approval(2, ask: nil, callID: "x"), toolCall(3, id: "x", conversation: "other"),
      toolCall(4, id: "x"),
    ])
    #expect(right.map(\.id) == [4, 3])
    #expect(right.first { $0.id == 4 }?.approvals.map(\.seq) == [2])
    #expect(right.first { $0.id == 3 }?.approvals.isEmpty == true)
  }

  @Test func anAsksBellIsOnTheCallOfItsOwnConversation() {
    let result = rows([asked(1, callID: "x"), toolCall(2, id: "x", conversation: "other")])
    #expect(result.first { $0.id == 2 }?.notifiedBy == nil)
    #expect(result.first { $0.id == 1 }?.notification?.toolCall == nil)
  }

  @Test func whenTwoAsksJoinOneCallTheNewestIsItsBell() {
    let result = rows([
      asked(1, ask: "1", callID: "x"), asked(2, ask: "2", callID: "x"), toolCall(3, id: "x"),
    ])
    #expect(result.first { $0.id == 3 }?.notifiedBy == 2)
  }

  @Test func anAnswerThatIsNeitherApprovedNorDeclinedIsJustAnswered() {
    let note = rows([asked(1), approval(2, answer: "future"), ended(3, where: "mac", waitedMs: nil)])
      .first?.notification
    #expect(note?.outcome.answer == nil && note?.outcome.text == "Answered on the Mac")
  }

  @Test func anApprovalFromANotificationWasAnsweredOnThePhone() {
    let note = rows([asked(1), approval(2, via: "notification")]).first?.notification
    #expect(note?.outcome.text == "Approved on the iPhone")
  }

  @Test func aDurationReadsInTheFewestWords() {
    #expect(AuditNotificationOutcome.duration(0) == "0s")
    #expect(AuditNotificationOutcome.duration(59.6) == "1m")
    #expect(AuditNotificationOutcome.duration(120) == "2m")
    #expect(AuditNotificationOutcome.duration(3600) == "1h")
    #expect(AuditNotificationOutcome.duration(-5) == "0s")
  }
}

// MARK: fx-microprotocol 5.19.0's own entries

/// `audit-log/notifications.jsonl` (fx-microprotocol's `docs/fixtures/`, copied): one entry of
/// each kind v5.19.0 adds, for one approval, Macromail's held mail, a first mail and a drop.
@Suite struct AuditNotificationsFixtureTests {
  private func entries() throws -> [AuditEntry] {
    let url = try #require(
      Bundle.module.url(
        forResource: "notifications", withExtension: "jsonl", subdirectory: "Fixtures/audit-log"))
    let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
    let frame =
      "{\"type\":\"audit-appended\",\"entries\":[\(lines.joined(separator: ","))],\"chain\":{\"ok\":true}}"
    guard case .appended(let entries, _)? = HarnessAuditEvent(payload: frame) else {
      Issue.record("the fixture did not decode")
      return []
    }
    #expect(entries.count == lines.count, "every line decodes")
    return entries
  }

  @Test func onlyTheResumeQueueAndTheFirstMailAreNotable() throws {
    #expect(try entries().filter(\.isNotable).map(\.seq) == [2, 12])
  }

  @Test func theEntriesFoldIntoOneRowPerAskAndTheRest() throws {
    let rows = AuditTrailRows.rows(try entries())
    #expect(rows.map(\.id) == [13, 12, 9, 3, 2, 1], "the notification entries fold under their asks")
    #expect(rows.map { $0.notification != nil } == [false, false, true, true, false, false])
  }

  @Test func theApprovalsAskIsOneNotificationWithEveryEntryOfIt() throws {
    let rows = AuditTrailRows.rows(try entries())
    let note = try #require(rows.first { $0.id == 3 }?.notification)
    #expect(note.shown.map(\.seq) == [4] && note.pushFailed.map(\.seq) == [5])
    #expect(note.dismissed.map(\.seq) == [6] && note.approvals.map(\.seq) == [7])
    #expect(note.ended?.seq == 8 && note.toolCall == nil, "its call isn't among the entries")
    #expect(note.callID == "toolu_01e")
    #expect(note.outcome.text == "Dismissed, then approved on the iPhone · 14s")
    #expect(
      note.deliveries == [
        "Pushed to 1 phone", "Shown on the iPhone", "Push failed: 410 Unregistered (device gone)",
      ])
  }

  @Test func theHeldMailsEntriesJoinByOrderThoughOnlyTheAskedNamesTheSessionKind() throws {
    let rows = AuditTrailRows.rows(try entries())
    let note = try #require(rows.first { $0.id == 9 }?.notification)
    #expect(note.shown.map(\.seq) == [10], "the shown names the mover")
    #expect(note.ended?.seq == 11, "the ended has only ask_kind held, and the same key")
    #expect(note.outcome.text == "Not answered" && note.wasOnScreen)
    #expect(note.headline == "Mail held: arch")
  }

  @Test func asksOfAgentsWithNoConversationNeverFoldTogether() {
    var one = asked(1, ask: "7", conversation: nil)
    one.agent = "a/one"
    var two = asked(2, ask: "7", conversation: nil)
    two.agent = "b/two"
    let rows = AuditTrailRows.rows([one, two])
    #expect(rows.count == 2)
    #expect(rows.allSatisfy { $0.notification != nil })
  }

  @Test func theResumeQueueReadsTheFixturesLists() throws {
    let rows = AuditTrailRows.rows(try entries())
    let report = try #require(rows.first { $0.id == 2 }?.resumeQueue)
    #expect(report.mode == "auto" && report.resumedCount == 2 && report.heldCount == 1)
    #expect(report.skippedCount == 0 && report.failedCount == 1 && report.hasProblems)
    #expect(report.headline == "Resumed 2 agents after a relaunch")
    #expect(report.resumed == ["arch/comms", "mitp/engineer"])
    #expect(report.held == [.init(agent: "mitp/reviewer-2", reason: "cap", detail: "")])
    #expect(report.failed == [.init(agent: "arch/review", reason: "", detail: "no such conversation")])
    #expect(rows.first { $0.id == 1 }?.resumeQueue == nil, "a start is a plain row")
  }

  @Test func theResumeQueueStillGivesCountsWhereAnEntryHasIntegersInsteadOfLists() throws {
    let queue = entry(
      5, "harness", agent: nil, conversation: nil,
      [
        "event": .string("resume-queue"), "resumed": .int(2), "held": .int(1),
        "skipped": .int(0), "failed": .int(0),
      ])
    let report = try #require(AuditTrailRows.rows([queue]).first?.resumeQueue)
    #expect(report.resumedCount == 2 && report.heldCount == 1 && report.hasProblems)
    #expect(report.resumed.isEmpty && report.held.isEmpty, "no lists to read")
    #expect(report.headline == "Resumed 2 agents after a relaunch")
  }
}

#if canImport(Observation)
  @MainActor @Suite struct AuditPresetSessionTests {
    private func makeSession(chain: String) -> AuditSession {
      let session = AuditSession(pageSize: 50)
      session.connect { _ in }
      session.receive(payload: "{\"type\":\"audit\",\"chain\":\(chain)}")
      session.show(.releasesAndInstalls)
      return session
    }

    @Test func aHarnessWithTheMarkGetsTheNotableFilter() {
      let session = makeSession(chain: chainJSON(seen: 0, unseen: 2))
      #expect(session.filter == AuditFilter(notable: true))
      #expect(session.followFilter == AuditFilter(notable: true))
      #expect(AuditPreset.matching(session.filter) == .releasesAndInstalls)
    }

    @Test func theFollowAndTheQueryCarryTheFilterAsSent() {
      let sent = SentBox()
      let session = AuditSession(pageSize: 50)
      session.connect { sent.payloads.append($0) }
      session.receive(payload: "{\"type\":\"audit\",\"chain\":\(chainJSON(seen: 0, unseen: 0))}")
      session.show(.releasesAndInstalls)
      #expect(sent.payloads.count == 2)
      #expect(sent.payloads.allSatisfy { $0.contains("\"notable\":true") })
      #expect(sent.payloads.allSatisfy { !$0.contains("\"kinds\"") && !$0.contains("categories") })
    }

    @Test func aPresetShownBeforeTheFirstFrameIsTheSameFilter() {
      let sent = SentBox()
      let session = AuditSession(pageSize: 50)
      session.connect { sent.payloads.append($0) }
      session.show(.releasesAndInstalls)
      #expect(session.filter == AuditFilter(notable: true))
      #expect(sent.payloads.allSatisfy { $0.contains("\"notable\":true") })
      session.receive(payload: "{\"type\":\"audit\",\"chain\":\(chainJSON(seen: 0, unseen: 1))}")
      #expect(session.filter == AuditFilter(notable: true))
      #expect(sent.payloads.count == 2, "the frame shows nothing again")
    }

    @Test func aFilterShownByHandBeatsAPresetShownBeforeTheFrame() {
      let session = AuditSession(pageSize: 50)
      session.connect { _ in }
      session.show(.releasesAndInstalls)
      let mine = AuditFilter(kinds: ["mail"])
      session.show(mine)
      session.receive(payload: "{\"type\":\"audit\",\"chain\":\(chainJSON(seen: 0, unseen: 1))}")
      #expect(session.filter == mine)
    }

    final class SentBox { var payloads: [String] = [] }
  }
#endif
