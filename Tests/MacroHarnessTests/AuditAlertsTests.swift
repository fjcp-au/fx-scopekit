import Foundation
import MacroHarness
import Testing

/// fx-microprotocol 6.9.0's audit additions (arch's `docs/2026-11-27-audit-vs-logs-design.md`):
/// routine, notable and alert, the Actions and Security presets, the rows and words of the new
/// kinds, an alert's push folded under its row, `hide_routine`, and `audit-notified` `alert`. The
/// fixture is `audit-log/alerts.jsonl` (copied from the owner, checked by
/// `AuditFixtureDriftTests`): one entry of each kind and event 6.9.0 adds.

private func fixtureEntries() throws -> [AuditEntry] {
  let url = try #require(
    Bundle.module.url(
      forResource: "alerts", withExtension: "jsonl", subdirectory: "Fixtures/audit-log"))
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

private func seqs(_ entries: [AuditEntry], where keep: (AuditEntry) -> Bool) -> [Int] {
  entries.filter(keep).map(\.seq).sorted()
}

private func entry(
  _ kind: String, seq: Int = 1, _ fields: [String: AuditValue] = [:], conversation: String? = nil
) -> AuditEntry {
  AuditEntry(
    seq: seq, at: "2026-11-27 11:00:00+08:00", kind: kind, agent: "a/b", conversation: conversation,
    fields: fields)
}

@Suite struct AuditAlertsRuleTests {
  @Test func theFixtureHasTheRoutineEntriesAndOnlyThose() throws {
    // the harness start and the two sandboxed, uncategorised tool calls
    #expect(seqs(try fixtureEntries(), where: \.isRoutine) == [1, 3, 7])
  }

  @Test func theFixtureHasTheNotableEntries() throws {
    // config; the script run; the fence denial; every access entry; the deleted and archived
    // agents; the break. Not the approvals, the ordinary denials, the push or the alerted
    #expect(seqs(try fixtureEntries(), where: \.isNotable) == [2, 6, 10, 11, 12, 14, 15, 16, 18])
  }

  @Test func theFixtureHasTheAlertsAndOnlyThose() throws {
    let entries = try fixtureEntries()
    #expect(seqs(entries, where: \.isAlert) == [10, 12, 18])
    let alerts = entries.filter { $0.isAlert }
    let routine = entries.filter { $0.isRoutine }
    #expect(alerts.allSatisfy { $0.isNotable }, "every alert is notable")
    #expect(routine.allSatisfy { !$0.isNotable && !$0.isAlert })
  }

  @Test func aToolCallFailsTowardsShowing() {
    func call(_ fields: [String: AuditValue]) -> AuditEntry { entry("tool-call", fields) }
    let routine: [String: AuditValue] = ["sandboxed": .bool(true), "outcome": .string("ok")]
    #expect(call(routine).isRoutine)
    #expect(call(routine.merging(["outcome": .string("error")]) { $1 }).isRoutine)
    #expect(!call(["outcome": .string("ok")]).isRoutine, "no sandboxed")
    #expect(!call(routine.merging(["sandboxed": .string("true")]) { $1 }).isRoutine, "not a bool")
    #expect(!call(routine.merging(["sandboxed": .bool(false)]) { $1 }).isRoutine)
    #expect(!call(routine.merging(["outcome": .string("declined")]) { $1 }).isRoutine)
    #expect(!call(routine.merging(["outcome": .string("a-newer-one")]) { $1 }).isRoutine)
    #expect(!call(routine.merging(["outcome": .null]) { $1 }).isRoutine)
    #expect(!call(routine.merging(["category": .string("commit")]) { $1 }).isRoutine)
  }

  @Test func theOtherRoutineEntries() {
    #expect(entry("harness", ["event": .string("started")]).isRoutine)
    #expect(!entry("harness", ["event": .string("resume-queue")]).isRoutine)
    for event in ["trimmed", "torn", "dropped"] {
      #expect(entry("audit", ["event": .string(event)]).isRoutine, "\(event)")
    }
    #expect(!entry("audit", ["event": .string("break")]).isRoutine)
    // a folded entry is never routine: it shows under its row
    for kind in ["script-run", "approval", "notification", "nano", "sandbox"] {
      #expect(!entry(kind, ["sandboxed": .bool(true), "outcome": .string("ok")]).isRoutine)
    }
  }

  @Test func aSandboxDenialIsAnAlertOnlyAtTheFence() {
    let denied: [String: AuditValue] = ["event": .string("denied"), "op": .string("file")]
    #expect(!entry("sandbox", denied).isAlert && !entry("sandbox", denied).isNotable)
    let fence = entry("sandbox", denied.merging(["fence": .bool(true)]) { $1 })
    #expect(fence.isAlert && fence.isNotable && fence.isFence)
    let flagged = entry("sandbox", denied.merging(["fence": .bool(false)]) { $1 })
    #expect(!flagged.isAlert && !flagged.isFence)
  }

  @Test func theNewEventsOfOldKindsAreNotable() {
    #expect(entry("agent", ["event": .string("deleted")]).isNotable)
    #expect(entry("agent", ["event": .string("archived")]).isNotable)
    // Since mitp 7.17.0: the harness archiving a finished helper does not move the badge.
    #expect(!entry("agent", ["event": .string("archived"), "by": .string("auto")]).isNotable)
    #expect(entry("agent", ["event": .string("archived"), "by": .string("felix")]).isNotable)
    #expect(entry("agent", ["event": .string("archived"), "by": .string("arch/comms")]).isNotable)
    #expect(entry("agent", ["event": .string("deleted"), "by": .string("sweep")]).isNotable)
    #expect(!entry("agent", ["event": .string("ended")]).isNotable, "a stop is not")
    #expect(entry("config", ["event": .string("rules")]).isNotable)
    for event in ["refused", "paired", "forgotten"] {
      #expect(entry("access", ["event": .string(event)]).isNotable)
    }
    #expect(entry("access", ["event": .string("refused")]).isAlert)
    #expect(!entry("access", ["event": .string("paired")]).isAlert)
    #expect(!entry("notification", ["event": .string("alerted")]).isNotable)
    #expect(!entry("brand-new-kind").isNotable && !entry("brand-new-kind").isRoutine)
  }
}

@Suite struct AuditAlertsRowTests {
  @Test func allShowsEveryEntryAndFoldsTheDenialAndTheAlert() throws {
    let rows = AuditTrailRows.rows(try fixtureEntries())
    #expect(rows.map(\.id) == Array((1...18).reversed()).filter { $0 != 8 && $0 != 13 })
    let call = try #require(rows.first { $0.id == 7 })
    #expect(call.sandboxDenials.map(\.seq) == [8], "joined by call_id")
    let refused = try #require(rows.first { $0.id == 12 })
    #expect(refused.alerts.map(\.seq) == [13] && refused.isAlert)
    #expect(try #require(rows.first { $0.id == 10 }).isAlert, "the fence denial has its own row")
    #expect(rows.first { $0.id == 9 }?.sandboxDenials.isEmpty == true, "its call is not held")
    #expect(rows.first { $0.id == 13 } == nil && rows.first { $0.id == 8 } == nil)
  }

  @Test func aDenialUnderItsCallMakesTheCallRowAnAlertWhenItIsTheFence() {
    let call = entry(
      "tool-call", seq: 1,
      ["tool": .string("run-shell"), "call_id": .string("c1"), "sandboxed": .bool(true)],
      conversation: "conv")
    let denial = entry(
      "sandbox", seq: 2,
      ["event": .string("denied"), "op": .string("file"), "call_id": .string("c1"), "fence": .bool(true)],
      conversation: "conv")
    let row = AuditTrailRows.rows([denial, call]).first
    #expect(AuditTrailRows.rows([denial, call]).count == 1)
    #expect(row?.entry.seq == 1 && row?.sandboxDenials.count == 1 && row?.isAlert == true)
  }

  @Test func aDenialOfAnotherConversationDoesNotJoin() {
    let call = entry("tool-call", seq: 1, ["call_id": .string("c1")], conversation: "one")
    let denial = entry(
      "sandbox", seq: 2, ["event": .string("denied"), "op": .string("network"), "call_id": .string("c1")],
      conversation: "two")
    #expect(AuditTrailRows.rows([call, denial]).count == 2)
  }

  @Test func theAlertedFoldsUnderTheRowItIsAboutWhateverFoldedIt() {
    // the alert is about a denial that is folded under its call: it goes to the call's row
    let call = entry("tool-call", seq: 1, ["call_id": .string("c1")], conversation: "conv")
    let denial = entry(
      "sandbox", seq: 2,
      ["event": .string("denied"), "op": .string("file"), "call_id": .string("c1"), "fence": .bool(true)],
      conversation: "conv")
    let alerted = entry(
      "notification", seq: 3, ["event": .string("alerted"), "what": .string("alert"), "about": .int(2)])
    let shown = entry(
      "notification", seq: 4,
      ["event": .string("shown"), "what": .string("alert"), "about": .int(2), "client": .string("mac")])
    let rows = AuditTrailRows.rows([call, denial, alerted, shown])
    #expect(rows.count == 1)
    #expect(rows.first?.alerts.map(\.seq) == [3, 4])
  }

  @Test func anAlertedWhoseEntryIsNotHeldIsARowOfItsOwn() {
    let alerted = entry(
      "notification", seq: 9, ["event": .string("alerted"), "what": .string("crash"), "about": .int(3)])
    let rows = AuditTrailRows.rows([alerted])
    #expect(rows.count == 1 && rows.first?.notification == nil)
    #expect(rows.first?.entry.eventHeadline == "Crash alert")
  }

  @Test func aShownOfWhatAlertIsNotANotificationRow() {
    let shown = entry(
      "notification", seq: 5,
      ["event": .string("shown"), "what": .string("alert"), "about": .int(99), "client": .string("phone")])
    let row = AuditTrailRows.rows([shown]).first
    #expect(row?.notification == nil, "it answers no ask")
    #expect(row?.entry.eventHeadline == "Alert shown on the iPhone")
  }

  @Test func anOldPushFailedStillFoldsAsItDid() throws {
    let entries = try fixtureEntries()
    let row = try #require(AuditTrailRows.rows(entries).first { $0.id == 17 })
    #expect(row.notification?.pushFailed.count == 1)
  }

  @Test func aHiddenToolCallLeavesItsScriptRunARowOfItsOwn() throws {
    // Actions hides a routine, sandboxed call; its script-run still shows (as its own row)
    let call = entry(
      "tool-call", seq: 1,
      [
        "tool": .string("release-gate"), "call_id": .string("c1"), "sandboxed": .bool(true),
        "outcome": .string("ok"),
      ], conversation: "conv")
    let run = entry(
      "script-run", seq: 2, ["script": .string("release-gate"), "call_id": .string("c1")],
      conversation: "conv")
    #expect(call.isRoutine)
    let all = AuditTrailRows.rows([call, run])
    #expect(all.map(\.id) == [1] && all.first?.scriptRuns.count == 1, "under All it folds")
    let shown = AuditTrailRows.rows([call, run].filter { !$0.isRoutine })
    #expect(shown.map(\.id) == [2], "under Actions it is a row of its own")
    #expect(shown.first?.scriptRuns.isEmpty == true)
  }

  @Test func theWordsOfTheNewKinds() throws {
    let words = Dictionary(
      uniqueKeysWithValues: try fixtureEntries().compactMap { e in e.eventHeadline.map { (e.seq, $0) } })
    #expect(words[2] == "Sandbox rules changed")
    #expect(words[4] == "Opened a five-minute pass")
    #expect(words[5] == "Granted a read pass for example.com")
    #expect(words[8] == "Denied: network to example.com:443 (\u{00D7}2)")
    #expect(words[9] == "Denied: file (deny(1) file-write-create /Users/me/.ssh/x)")
    #expect(words[11] == "Phone paired")
    #expect(words[12] == "Refused 4 remote requests from 192.168.1.77")
    #expect(words[13] == "Alert pushed to 1 phone")
    #expect(words[14] == "Phone forgotten")
    #expect(words[15] == "Deleted arch/designer-7 (3 files)")
    #expect(words[16] == "Archived arch/designer-7 (2 files)")
    #expect(words[1] == nil && words[3] == nil && words[6] == nil, "the old kinds are the app's")
    #expect(words[17] == nil && words[18] == nil)
  }

  @Test func theWordsAtTheEdges() {
    #expect(
      entry("access", ["event": .string("refused"), "count": .int(1), "remote": .string("10.0.0.1")])
        .eventHeadline == "Refused 1 remote request from 10.0.0.1")
    #expect(entry("agent", ["event": .string("deleted"), "segments": .int(1)]).eventHeadline == "Deleted a/b (1 file)")
    #expect(entry("agent", ["event": .string("archived")]).eventHeadline == "Archived a/b")
    #expect(entry("sandbox", ["event": .string("denied"), "op": .string("network")]).eventHeadline
      == "Denied: network to a host")
    #expect(entry("approval", ["grants": .string("read-pass")]).eventHeadline == "Granted a read pass")
    #expect(entry("approval", ["grants": .string("a-newer-grant")]).eventHeadline == "Granted a-newer-grant")
    #expect(entry("approval", ["answer": .string("approved")]).eventHeadline == nil, "no grant")
    #expect(entry("approval", ["grants": .string("")]).eventHeadline == nil)
    #expect(entry("notification", ["event": .string("alerted"), "what": .string("script"), "pushed": .int(0), "client": .string("mac")])
      .eventHeadline == "Script alert shown on the Mac")
    #expect(entry("access", ["event": .string("a-new-event")]).eventHeadline == nil)
  }
}

@Suite struct AuditAlertsPresetTests {
  @Test func theBarOpensOnActionsAndKeepsTheDesignsOrder() {
    #expect(AuditPreset.defaultPreset == .actions)
    #expect(
      AuditPreset.allCases.prefix(7).map(\.title) == [
        "Actions", "All", "Security", "Notifications", "Releases and installs", "Agents", "Mail",
      ])
  }

  @Test func theFiltersAreWhatTheyShouldBe() {
    #expect(AuditPreset.actions.filter == AuditFilter(hideRoutine: true))
    #expect(AuditPreset.all.filter.isEmpty && !AuditPreset.actions.filter.isEmpty)
    #expect(
      Set(AuditPreset.security.filter.kinds) == ["sandbox", "access", "config", "audit", "approval"])
    #expect(AuditPreset.matching(AuditFilter(hideRoutine: true)) == .actions)
    #expect(AuditPreset.matching(AuditFilter()) == .all)
    #expect(AuditPreset.matching(AuditPreset.security.filter) == .security)
  }

  @Test func securityKeepsOnlyTheApprovalsThatGrantedAPass() throws {
    let entries = try fixtureEntries()
    let kept = entries.filter { AuditPreset.security.filter.kinds.contains($0.kind) }
      .filter(AuditPreset.security.keeps)
    #expect(kept.map(\.seq).sorted() == [2, 4, 5, 8, 9, 10, 11, 12, 14, 18])
    #expect(!AuditPreset.security.keeps(entry("approval", ["answer": .string("approved")])))
    #expect(AuditPreset.mail.keeps(entry("approval")), "the other presets are their filters")
  }

  @Test func onlySecurityHasARuleBeyondItsFilter() throws {
    let entries = try fixtureEntries()
    for preset in AuditPreset.allCases where preset != .security {
      #expect(entries.allSatisfy(preset.keeps), "\(preset) is its filter")
    }
  }

  @Test func hideRoutineGoesOnTheWireOnlyWhenSet() {
    #expect(!HarnessAuditInput.query(filter: AuditFilter()).payload.contains("hide_routine"))
    #expect(
      !HarnessAuditInput.follow(filter: AuditFilter(notable: true)).payload.contains("hide_routine"))
    let payload = HarnessAuditInput.query(filter: AuditFilter(hideRoutine: true)).payload
    #expect(payload.contains("\"hide_routine\":true"))
    #expect(HarnessAuditInput.follow(filter: AuditFilter(hideRoutine: true)).payload.contains("\"hide_routine\":true"))
  }
}

@Suite struct AuditAlertsWireTests {
  @Test func anAlertReportCarriesTheSeqNotASession() throws {
    let notified = AuditNotified(
      target: .alert(seq: 12), what: .alert, title: "Refused 4 remote requests", body: "from 1.2.3.4",
      shownAt: "2026-11-27 11:08:02+08:00")
    let payload = HarnessAuditInput.notified(notified).payload
    let object = try #require(
      try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any])
    #expect(object["type"] as? String == "audit-notified")
    #expect(object["what"] as? String == "alert")
    #expect(object["seq"] as? Int == 12)
    #expect(object["session"] == nil && object["location"] == nil)
    #expect(object["title"] as? String == "Refused 4 remote requests")
  }
}

#if canImport(Observation)
  @MainActor @Suite struct AuditAlertsSessionTests {
    final class SentBox { var payloads: [String] = [] }

    private func connected(_ sent: SentBox) -> AuditSession {
      let session = AuditSession(pageSize: 50)
      session.connect { sent.payloads.append($0) }
      session.receive(payload: "{\"type\":\"audit\",\"chain\":{\"ok\":true,\"seen\":0}}")
      return session
    }

    /// An `audit-page` of entries given as the JSON of each (`raw`).
    private func page(_ raw: [String]) -> String {
      "{\"type\":\"audit-page\",\"entries\":[\(raw.joined(separator: ","))],\"chain\":{\"ok\":true,\"seen\":0}}"
    }

    private func raw(_ seq: Int, _ kind: String, _ more: String = "") -> String {
      "{\"v\":1,\"seq\":\(seq),\"at\":\"2026-11-27 11:00:00+08:00\",\"kind\":\"\(kind)\"\(more)}"
    }

    @Test func theActionsPresetAsksTheHarnessToHideTheRoutineEntries() {
      let sent = SentBox()
      let session = connected(sent)
      session.show(.actions)
      #expect(sent.payloads.count == 2)
      #expect(sent.payloads.allSatisfy { $0.contains("\"hide_routine\":true") })
      #expect(session.shownPreset == .actions)
    }

    @Test func theSessionShowsWhatTheHarnessSentUnderActionsAndAll() {
      let session = connected(SentBox())
      session.show(.actions)
      let routine = raw(1, "tool-call", ",\"sandboxed\":true,\"outcome\":\"ok\"")
      let shown = raw(2, "script-run", ",\"script\":\"x\"")
      session.receive(payload: page([shown, routine]))
      #expect(session.visibleEntries.count == 2, "the harness did the hiding")
    }

    @Test func theSecurityPresetKeepsOnlyGrantingApprovals() {
      let session = connected(SentBox())
      session.show(.security)
      let plain = raw(1, "approval", ",\"answer\":\"approved\"")
      let grant = raw(2, "approval", ",\"grants\":\"five-minutes\"")
      let denied = raw(3, "sandbox", ",\"event\":\"denied\"")
      session.receive(payload: page([denied, grant, plain]))
      #expect(session.visibleEntries.map(\.seq) == [3, 2])
    }

    @Test func anAlertReportAndAnAskReportBothGo() {
      let sent = SentBox()
      let session = connected(sent)
      #expect(session.report(AuditNotified(target: .alert(seq: 3), what: .alert, title: "t")))
      #expect(sent.payloads.count == 1 && sent.payloads[0].contains("\"seq\":3"))
      #expect(
        session.report(AuditNotified(target: .session("s1"), what: .ask, ask: "1", title: "t")))
      #expect(sent.payloads.count == 2)
    }

    @Test func aFilterShownByHandClearsThePreset() {
      let session = connected(SentBox())
      session.show(.security)
      #expect(session.shownPreset == .security)
      session.show(AuditFilter(kinds: ["mail"]))
      #expect(session.shownPreset == nil)
    }
  }
#endif
