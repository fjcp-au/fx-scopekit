import Foundation
import MacroHarness
import Testing

/// The nanoagents in the audit trail (fx-microprotocol 6.1.0): the wire, the session's
/// reporting, and the rows folded from `audit-log/nano.jsonl` (copied from fx-microprotocol's
/// `docs/fixtures/`).

private let longAgo = "2020-01-01 00:00:00+00:00"

private func chainJSON(nanoSeq: Int? = nil, head: Int = 7) -> String {
  let nano = nanoSeq.map { ",\"nano_seq\":\($0)" } ?? ""
  return "{\"ok\":true,\"head\":{\"seq\":\(head),\"hash\":\"h\(head)\",\"at\":\"\(longAgo)\"},"
    + "\"first_kept\":{\"seq\":1,\"prev\":\"\",\"day\":\"\"},\"breaks\":[],\"seen\":0,\"unseen\":0\(nano)}"
}

@Suite struct AuditNanoWireTests {
  private func event(_ payload: String) -> HarnessAuditEvent? { HarnessAuditEvent(payload: payload) }

  @Test func aChainWithNanoSeqSaysTheHarnessTakesNanoReports() throws {
    guard case .snapshot(let chain)? = event("{\"type\":\"audit\",\"chain\":\(chainJSON(nanoSeq: 5))}")
    else {
      Issue.record("the snapshot did not decode")
      return
    }
    #expect(chain.nanoSeq == 5 && chain.carriesNano)
  }

  @Test func zeroIsStillAPresentNanoSeq() throws {
    guard case .snapshot(let chain)? = event("{\"type\":\"audit\",\"chain\":\(chainJSON(nanoSeq: 0))}")
    else {
      Issue.record("the snapshot did not decode")
      return
    }
    #expect(chain.nanoSeq == 0 && chain.carriesNano)
  }

  @Test func aChainWithoutItMeansNoNanoSending() throws {
    guard case .snapshot(let chain)? = event("{\"type\":\"audit\",\"chain\":\(chainJSON())}") else {
      Issue.record("the snapshot did not decode")
      return
    }
    #expect(chain.nanoSeq == nil && !chain.carriesNano)
  }

  @Test func anAuditNanoFrameCarriesTheNewCursor() throws {
    guard case .nano(let chain)? = event("{\"type\":\"audit-nano\",\"chain\":\(chainJSON(nanoSeq: 9, head: 8))}")
    else {
      Issue.record("the frame did not decode")
      return
    }
    #expect(chain.nanoSeq == 9)
    #expect(event("{\"type\":\"audit-nano\",\"chain\":\(chainJSON(nanoSeq: 9))}")?.chain?.nanoSeq == 9)
  }

  @Test func aRefusedNanoFrameNamesItsKind() {
    let frame = "{\"type\":\"audit-error\",\"kind\":\"nano\",\"detail\":\"more than 300 entries a minute\"}"
    guard case .refused(let kind, let detail)? = event(frame) else {
      Issue.record("the refusal did not decode")
      return
    }
    #expect(kind == .nano && detail == "more than 300 entries a minute")
  }

  @Test func theInputIsTheClientIDAndTheEntriesAsTheyAre() throws {
    let entry = AuditValue(json: [
      "event": "prompt", "client_seq": 1, "nano": "n", "answer": 1, "bytes": 212, "retry": true,
    ])
    let payload = HarnessAuditInput.nano(clientID: "c-1", entries: [entry]).payload
    let object = try #require(
      try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any])
    #expect(object["type"] as? String == "audit-nano" && object["client_id"] as? String == "c-1")
    let entries = try #require(object["entries"] as? [[String: Any]])
    #expect(entries.count == 1)
    #expect(entries[0]["event"] as? String == "prompt" && entries[0]["client_seq"] as? Int == 1)
    #expect(entries[0]["retry"] as? Bool == true)
  }
}

#if canImport(Observation)
  @MainActor
  @Suite struct AuditNanoSessionTests {
    @MainActor final class Sent { var payloads: [String] = [] }

    private func makeSession() -> (AuditSession, Sent) {
      let sent = Sent()
      let session = AuditSession(anchor: AuditAnchor(), pageSize: 50, now: { Date() })
      session.connect { sent.payloads.append($0) }
      return (session, sent)
    }

    private let one = [AuditValue(json: ["event": "prompt", "client_seq": 1])]

    @Test func nothingIsReportedBeforeTheChainSaysTheHarnessTakesIt() {
      let (session, sent) = makeSession()
      #expect(!session.offersNano && session.nanoSeq == nil)
      #expect(!session.reportNano(clientID: "c", entries: one))
      session.receive(payload: "{\"type\":\"audit\",\"chain\":\(chainJSON())}")
      #expect(!session.offersNano, "a chain with no nano_seq: an older harness")
      #expect(!session.reportNano(clientID: "c", entries: one))
      #expect(sent.payloads.isEmpty)
    }

    @Test func nothingIsReportedWhileNotConnected() {
      let session = AuditSession(anchor: AuditAnchor(), pageSize: 50, now: { Date() })
      session.receive(payload: "{\"type\":\"audit\",\"chain\":\(chainJSON(nanoSeq: 0))}")
      #expect(session.offersNano)
      #expect(!session.reportNano(clientID: "c", entries: one))
    }

    @Test func aHarnessThatOffersItIsSentTheFrame() throws {
      let (session, sent) = makeSession()
      session.receive(payload: "{\"type\":\"audit\",\"chain\":\(chainJSON(nanoSeq: 4))}")
      #expect(session.offersNano && session.nanoSeq == 4)
      #expect(session.reportNano(clientID: "c-1", entries: one))
      let payload = try #require(sent.payloads.last)
      let object = try #require(
        try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any])
      #expect(object["type"] as? String == "audit-nano" && object["client_id"] as? String == "c-1")
    }

    @Test func theAnswerRaisesTheCursorAndTheCount() {
      let (session, _) = makeSession()
      session.receive(payload: "{\"type\":\"audit\",\"chain\":\(chainJSON(nanoSeq: 0))}")
      #expect(session.nanoAnswers == 0)
      session.receive(payload: "{\"type\":\"audit-nano\",\"chain\":\(chainJSON(nanoSeq: 2, head: 8))}")
      #expect(session.nanoAnswers == 1 && session.nanoSeq == 2)
    }

    @Test func aRefusedFrameIsCountedAndWritesNothingElse() {
      let (session, _) = makeSession()
      session.receive(payload: "{\"type\":\"audit\",\"chain\":\(chainJSON(nanoSeq: 3))}")
      #expect(session.nanoRefusals == 0)
      session.receive(
        payload: "{\"type\":\"audit-error\",\"kind\":\"nano\",\"detail\":\"an answer's outcome is not one of\"}")
      #expect(session.nanoRefusals == 1 && session.nanoSeq == 3)
      #expect(session.refusal == nil, "a report is fire and forget: it never blanks the trail's list")
      #expect(session.reportRefusal?.kind == .nano)
    }
  }
#endif

@Suite struct AuditNanoFixtureTests {
  private func entries() throws -> [AuditEntry] {
    let url = try #require(
      Bundle.module.url(
        forResource: "nano", withExtension: "jsonl", subdirectory: "Fixtures/audit-log"))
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

  private func rows() throws -> [AuditTrailRow] { AuditTrailRows.rows(try entries()) }

  @Test func noNanoEntryIsNotable() throws {
    let all = try entries()
    #expect(all.filter { $0.kind == "nano" }.count == 13)
    #expect(all.filter { $0.kind == "nano" }.allSatisfy { !$0.isNotable })
  }

  @Test func eachAnswerIsOneRowAndTheDropIsItsOwn() throws {
    let rows = try rows()
    // Newest first: the mail, the retry, the failed try, the drop, the first answer, the start.
    #expect(rows.map(\.id) == [15, 13, 11, 10, 2, 1])
    #expect(rows.map { $0.nanoAnswer != nil } == [false, true, true, false, true, false])
    #expect(rows.first { $0.id == 10 }?.nanoDropped != nil)
  }

  @Test func theFirstAnswerHoldsItsToolsItsPushAndItsNotification() throws {
    let answer = try #require(try rows().first { $0.id == 2 }?.nanoAnswer)
    #expect(answer.entries.map(\.seq) == [2, 3, 4, 5, 6, 7, 8, 9])
    #expect(answer.prompt?.seq == 2 && answer.answer?.seq == 8)
    #expect(answer.toolCalls.map(\.tool) == ["read_file", "write_file", "git_commit"])
    #expect(answer.shown.map(\.seq) == [9] && answer.wasNotified)
    #expect(answer.pushes.count == 1)
    let push = try #require(answer.pushes.first)
    #expect(push.ask == "a1" && push.asked?.seq == 6 && push.ended?.seq == 7)
    #expect(push.headline == "Push of fx-notes?" && push.message == "Add the plan")
    #expect(push.outcome == "cancelled" && push.outcomeText == "Cancelled")
    #expect(push.waited == 8.2 && !push.wasAllowed)
  }

  @Test func anUnnamedConversationShowsTheModelAndNeverAPromptsWords() throws {
    let answer = try #require(try rows().first { $0.id == 2 }?.nanoAnswer)
    #expect(answer.title == nil && answer.model == "claude-sonnet-5")
    #expect(answer.label == "claude-sonnet-5")
    #expect(answer.headline == "Nanoagent · claude-sonnet-5 answered")
    #expect(answer.mode == "repo" && answer.repo == "fx-notes" && answer.provider == "anthropic")
    #expect(answer.promptBytes == 212 && answer.answerBytes == 640)
    #expect(answer.inputTokens == 5210 && answer.outputTokens == 388)
    #expect(answer.status == nil && !answer.isProblem && answer.duration != nil)
    #expect(answer.summary == "1 file changed, 1 commit")
  }

  @Test func aNamedConversationShowsItsTitle() throws {
    let answer = try #require(try rows().first { $0.id == 13 }?.nanoAnswer)
    #expect(answer.title == "Trip planning" && answer.headline == "Nanoagent · Trip planning answered")
    #expect(answer.isRetry && answer.number == 2)
  }

  @Test func aFailedTryKeepsItsOwnRowBesideItsRetry() throws {
    let failed = try #require(try rows().first { $0.id == 11 }?.nanoAnswer)
    #expect(failed.number == 1 && !failed.isRetry)
    #expect(failed.outcome == "failed" && failed.isProblem)
    #expect(failed.status == "Failed: the provider timed out")
    let retry = try #require(try rows().first { $0.id == 13 }?.nanoAnswer)
    #expect(failed.nano == retry.nano, "one conversation, two answers")
  }

  @Test func theDropReadsAsLostEntries() throws {
    let dropped = try #require(try rows().first { $0.id == 10 }?.nanoDropped)
    #expect(dropped.count == 3 && dropped.oldestClientAt == "2026-11-24 14:16:02+11:00")
    #expect(dropped.headline == "3 nanoagent entries lost before this Mac got them")
  }

  @Test func theClientsOwnFieldsReadOnTheEntries() throws {
    let prompt = try #require(try entries().first { $0.seq == 2 })
    #expect(prompt.clientSeq == 1 && prompt.clientID == "7b0e5a52-3c1d-4a8e-9f60-2d4c8e1b7a35")
    #expect(prompt.nanoID == "c3f1d0a2-6e84-4b1a-8d57-0a9e2f4b6c18" && prompt.nanoAnswerNumber == 1)
    #expect(prompt.clientAt == "2026-11-24 14:00:03+11:00" && prompt.clientDate != nil)
    let dropped = try #require(try entries().first { $0.seq == 10 })
    #expect(dropped.clientSeq == nil && dropped.nanoID == nil && dropped.nanoAnswerNumber == nil)
  }

  @Test func whatTheFolderCantPlaceStaysAPlainRow() throws {
    var all = try entries()
    let base = try #require(all.first { $0.seq == 2 })
    func variant(seq: Int, without key: String? = nil, event: String? = nil) -> AuditEntry {
      var copy = base
      copy.seq = seq
      if let key { copy.fields[key] = nil }
      if let event { copy.fields["event"] = .string(event) }
      return copy
    }
    all.append(variant(seq: 16, without: "answer"))
    all.append(variant(seq: 17, without: "nano"))
    all.append(variant(seq: 18, event: "a-future-event"))
    let rows = AuditTrailRows.rows(all)
    for seq in [16, 17, 18] {
      let row = try #require(rows.first { $0.id == seq })
      #expect(row.nanoAnswer == nil && row.nanoDropped == nil, "seq \(seq) stands alone")
    }
  }

  @Test func anEndedWithNoAskedItFoldsStillShowsItsOutcome() throws {
    let ended = try #require(try entries().first { $0.seq == 7 })
    let rows = AuditTrailRows.rows([ended])
    let answer = try #require(rows.first?.nanoAnswer)
    #expect(answer.pushes.count == 1 && answer.pushes[0].asked == nil)
    #expect(answer.pushes[0].outcomeText == "Cancelled")
    #expect(answer.headline == "Nanoagent · a nanoagent")
    #expect(answer.status == nil, "no prompt held, so nothing to say was missing")
  }

  @Test func anAnswerWithNoAnswerEntryReadsAsNoneRecorded() throws {
    let prompt = try #require(try entries().first { $0.seq == 2 })
    let answer = try #require(AuditTrailRows.rows([prompt]).first?.nanoAnswer)
    #expect(answer.headline == "Nanoagent · claude-sonnet-5 was asked")
    #expect(answer.status == "No answer recorded")
  }

  @Test func theNanoagentsPresetKeepsOnlyThem() throws {
    let kinds = Set(try entries().filter { AuditPreset.nanoagents.filter.kinds.contains($0.kind) }.map(\.kind))
    #expect(kinds == ["nano"])
  }
}
