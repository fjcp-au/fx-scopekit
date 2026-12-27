import Foundation
import MacroHarness
import Testing

/// fx-microprotocol 6.14.0's reported-script notifications (arch's
/// `docs/2026-11-27-reported-script-notifications-design.md`, scki-1): a push for a new or
/// changed script says why on its folded row, and the git scripts' routine runs stop moving the
/// badge.

private func entry(
  _ kind: String, seq: Int = 1, _ fields: [String: AuditValue] = [:]
) -> AuditEntry {
  AuditEntry(
    seq: seq, at: "2026-11-27 16:00:00+11:00", kind: kind, agent: "a/b", conversation: nil,
    fields: fields)
}

private func scriptAlert(why: String?, pushed: Int? = nil, client: String? = nil) -> AuditEntry {
  var fields: [String: AuditValue] = [
    "event": .string("alerted"), "what": .string("script"), "script": .string("my-script"),
    "about": .int(4),
  ]
  if let why { fields["why"] = .string(why) }
  if let pushed { fields["pushed"] = .int(pushed) }
  if let client { fields["client"] = .string(client) }
  return entry("notification", seq: 5, fields)
}

@Suite struct ScriptAlertWordsTests {
  @Test func eachReasonHasItsWords() {
    let cases: [(String, String)] = [
      ("new", "Pushed: new script, to 2 phones"),
      ("changed", "Pushed: changed script, to 2 phones"),
      ("helpers-changed", "Pushed: helpers changed, to 2 phones"),
      ("notify", "Pushed: every run, to 2 phones"),
    ]
    for (why, words) in cases {
      #expect(scriptAlert(why: why, pushed: 2).eventHeadline == words, "\(why)")
    }
  }

  @Test func theReasonEnumReadsTheWire() {
    #expect(AuditScriptAlertReason(wire: "new") == .new)
    #expect(AuditScriptAlertReason(wire: "changed") == .changed)
    #expect(AuditScriptAlertReason(wire: "helpers-changed") == .helpersChanged)
    #expect(AuditScriptAlertReason(wire: "notify") == .notify)
    #expect(AuditScriptAlertReason(wire: "a-newer-reason") == nil)
    #expect(scriptAlert(why: "changed").scriptAlertReason == .changed)
    #expect(scriptAlert(why: nil).scriptAlertReason == nil)
  }

  @Test func onePhoneIsSingular() {
    #expect(scriptAlert(why: "new", pushed: 1).eventHeadline == "Pushed: new script, to 1 phone")
  }

  @Test func noPhoneReachedSaysScriptAlertAndWhy() {
    #expect(scriptAlert(why: "changed", pushed: 0).eventHeadline == "Script alert: changed script")
    #expect(scriptAlert(why: "notify").eventHeadline == "Script alert: every run")
  }

  @Test func anUnknownOrMissingReasonIsAPlainScriptAlert() {
    #expect(scriptAlert(why: "a-newer-reason", pushed: 2).eventHeadline == "Script alert pushed to 2 phones")
    #expect(scriptAlert(why: nil, pushed: 0, client: "mac").eventHeadline == "Script alert shown on the Mac")
    #expect(scriptAlert(why: nil).eventHeadline == "Script alert")
  }

  @Test func aCrashAlertNeverTakesAScriptReason() {
    let crash = entry(
      "notification",
      ["event": .string("alerted"), "what": .string("crash"), "why": .string("new"), "pushed": .int(1)])
    #expect(crash.scriptAlertReason == nil)
    #expect(crash.eventHeadline == "Crash alert pushed to 1 phone")
  }
}

@Suite struct ScriptNotableTests {
  @Test func theGitScriptsAreNoLongerNotable() {
    for name in ["git-push", "git-branch-delete", "git-update-branch"] {
      #expect(!entry("script-run", ["script": .string(name)]).isNotable, "\(name)")
    }
    #expect(AuditEntry.gitScripts == ["git-push", "git-branch-delete", "git-update-branch"])
  }

  @Test func everyOtherScriptStaysNotable() {
    for name in ["release-gate", "git-pushy", "a-script-from-the-future"] {
      #expect(entry("script-run", ["script": .string(name)]).isNotable, "\(name)")
    }
    #expect(entry("script-run").isNotable, "a run with no name")
  }

  @Test func aScriptPushIsNotableAndOtherAlertedAreNot() {
    #expect(scriptAlert(why: "new").isNotable)
    #expect(scriptAlert(why: nil).isNotable, "whatever its reason")
    #expect(
      !entry("notification", ["event": .string("alerted"), "what": .string("crash")]).isNotable)
    #expect(
      !entry("notification", ["event": .string("shown"), "what": .string("script")]).isNotable)
  }

  @Test func theScriptRunsNewFieldsRead() {
    let run = entry(
      "script-run",
      ["script": .string("deploy"), "helpers_sha": .string("abc123"), "notify": .bool(true)])
    #expect(run.script == "deploy" && run.helpersSha == "abc123" && run.scriptNotifies)
    let plain = entry("script-run", ["script": .string("deploy")])
    #expect(plain.helpersSha == nil && !plain.scriptNotifies)
    #expect(entry("script-run", ["notify": .string("yes")]).scriptNotifies == false)
  }
}

/// The owner's fixture, `audit-log/script-notify.jsonl` (copied from fx-microprotocol 6.14.0,
/// checked by `AuditFixtureDriftTests`): the git scripts' runs, a push for each reason, and one
/// for a reason from the future (`quarantined`).
@Suite struct ScriptNotifyFixtureTests {
  private func entries() throws -> [AuditEntry] {
    let url = try #require(
      Bundle.module.url(
        forResource: "script-notify", withExtension: "jsonl", subdirectory: "Fixtures/audit-log"))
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

  @Test func theGitScriptRunsAreNotNotableButTheRestAre() throws {
    let all = try entries()
    // the git runs (1, 3) drop out; the other runs (5, 7, 10) and every script push stay
    #expect(all.filter(\.isNotable).map(\.seq).sorted() == [2, 4, 5, 6, 7, 8, 9, 10])
  }

  @Test func theRunsCarryTheirNewFields() throws {
    let all = try entries()
    let bySeq = Dictionary(uniqueKeysWithValues: all.map { ($0.seq, $0) })
    #expect(bySeq[1]?.script == "git-update-branch")
    #expect(bySeq[5]?.scriptNotifies == true)
    #expect(bySeq[1]?.scriptNotifies == false)
    #expect(bySeq[3]?.helpersSha?.hasPrefix("8bedff") == true)
    #expect(bySeq[7]?.helpersSha == nil)
  }

  @Test func eachPushReadsItsReason() throws {
    let all = try entries()
    let reasons = all.filter { $0.kind == "notification" }.map(\.scriptAlertReason)
    #expect(reasons == [.changed, .helpersChanged, .notify, .new, nil])
    // a reason this build doesn't know reads as the plain row
    #expect(all.first { $0.seq == 9 }?.eventHeadline == "Script alert pushed to 1 phone")
  }

  @Test func theRowsSayWhy() throws {
    let headlines = try entries().filter { $0.kind == "notification" }.map(\.eventHeadline)
    #expect(
      headlines == [
        "Pushed: changed script, to 2 phones",
        "Pushed: helpers changed, to 2 phones",
        "Pushed: every run, to 2 phones",
        "Script alert: new script",
        "Script alert pushed to 1 phone",
      ])
  }
}
