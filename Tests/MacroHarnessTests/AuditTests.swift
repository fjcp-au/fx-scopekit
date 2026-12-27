import Foundation
import MacroHarness
import Testing

/// The audit session (fx-agents-arch's `docs/plans/2026-11-22-audit-log-design.md`): its
/// frames, the client, and the anchor with its alarm rules.

/// A head's `at` that is old for any `now` a test uses, so a head without one given counts
/// as one a retention trim may have taken.
private let longAgo = "2020-01-01 00:00:00+00:00"

private func chainJSON(
  ok: Bool = true, head: (Int, String)? = (7, "h7"), at: String = longAgo, keptSeq: Int? = 1,
  keptPrev: String = "", keptDay: String = "", breaks: [(Int, String)] = []
) -> String {
  var parts = ["\"ok\":\(ok)"]
  if let head {
    parts.append("\"head\":{\"seq\":\(head.0),\"hash\":\"\(head.1)\",\"at\":\"\(at)\"}")
  }
  if let keptSeq {
    parts.append(
      "\"first_kept\":{\"seq\":\(keptSeq),\"prev\":\"\(keptPrev)\",\"day\":\"\(keptDay)\"}")
  }
  let list = breaks.map { "{\"seq\":\($0.0),\"kind\":\"\($0.1)\"}" }.joined(separator: ",")
  parts.append("\"breaks\":[\(list)]")
  return "{" + parts.joined(separator: ",") + "}"
}

private func chain(
  ok: Bool = true, head: (Int, String)? = (7, "h7"), at: String = longAgo, keptSeq: Int? = 1,
  keptPrev: String = "", keptDay: String = "", breaks: [(Int, String)] = []
) -> AuditChain {
  let json = "{\"type\":\"audit\",\"chain\":" + chainJSON(
    ok: ok, head: head, at: at, keptSeq: keptSeq, keptPrev: keptPrev, keptDay: keptDay,
    breaks: breaks) + "}"
  guard case .snapshot(let chain)? = HarnessAuditEvent(payload: json) else {
    fatalError("chain fixture did not decode")
  }
  return chain
}

private func entryJSON(_ seq: Int, kind: String = "tool-call", extra: String = "") -> String {
  "{\"v\":1,\"seq\":\(seq),\"at\":\"2026-11-22 21:14:03+08:00\",\"kind\":\"\(kind)\","
    + "\"agent\":\"arch/designer-3\",\"prev\":\"p\(seq)\",\"hash\":\"h\(seq)\"\(extra)}"
}

private func pageJSON(_ seqs: [Int], next: Int? = nil, chain: String = chainJSON()) -> String {
  let entries = seqs.map { entryJSON($0) }.joined(separator: ",")
  let next = next.map { ",\"next\":\($0)" } ?? ""
  return "{\"type\":\"audit-page\",\"entries\":[\(entries)]\(next),\"chain\":\(chain)}"
}

@Suite struct AuditWireTests {
  private func event(_ payload: String) -> HarnessAuditEvent? { HarnessAuditEvent(payload: payload) }

  @Test func theKindIsAuditAtTheMacrospaceRoot() {
    #expect(HarnessKind.audit == "audit")
    #expect(HarnessKind.auditLocation == ".")
  }

  @Test func aToolCallEntryKeepsEveryFieldItCameWith() throws {
    let extra =
      ",\"conversation\":\"2026-11-22-125428+0800\",\"microspace\":\"/x/fx-agents-arch\","
      + "\"host\":\"example-mac\",\"tool\":\"run-shell\",\"call_id\":\"c9\","
      + "\"args\":{\"command\":\"ls\"},\"sandboxed\":true,\"outcome\":\"ok\",\"duration_ms\":42,"
      + "\"exit_code\":0,\"category\":\"commit\",\"future\":[1,\"x\",null]"
    let payload =
      "{\"type\":\"audit-appended\",\"entries\":[\(entryJSON(5, extra: extra))],\"chain\":\(chainJSON())}"
    guard case .appended(let entries, _)? = event(payload) else {
      Issue.record("not an appended frame")
      return
    }
    let entry = try #require(entries.first)
    #expect(entry.seq == 5 && entry.version == 1 && entry.kind == "tool-call")
    #expect(entry.at == "2026-11-22 21:14:03+08:00" && entry.date != nil)
    #expect(entry.agent == "arch/designer-3" && entry.conversation == "2026-11-22-125428+0800")
    #expect(entry.microspace == "/x/fx-agents-arch" && entry.host == "example-mac")
    #expect(entry.prev == "p5" && entry.hash == "h5" && entry.id == 5)
    #expect(entry.tool == "run-shell" && entry.callID == "c9")
    #expect(entry.args == .object(["command": .string("ls")]))
    #expect(entry.sandboxed == true && entry.outcome == "ok")
    #expect(entry.durationMs == 42 && entry.exitCode == 0 && entry.category == "commit")
    #expect(!entry.truncated && !entry.isUrgent)
    #expect(entry.fields["future"] == .array([.int(1), .string("x"), .null]), "a newer field is kept")
    #expect(entry.fields["seq"] == nil && entry.fields["hash"] == nil, "the common ones are typed")
  }

  @Test func theOtherKindsOwnFields() throws {
    let approval = entryJSON(
      6, kind: "approval",
      extra: ",\"subject\":\"git push\",\"answer\":\"yes\",\"via\":\"phone\",\"call_id\":\"c9\"")
    let mail = entryJSON(
      7, kind: "mail", extra: ",\"subject\":\"Stop\",\"urgent\":true,\"from\":\"a\",\"to\":\"b\"")
    let odd = entryJSON(8, kind: "somethingnew", extra: ",\"truncated\":true")
    let payload =
      "{\"type\":\"audit-page\",\"entries\":[\(approval),\(mail),\(odd)],\"chain\":\(chainJSON())}"
    guard case .page(let entries, _, _)? = event(payload) else {
      Issue.record("not a page")
      return
    }
    #expect(entries[0].via == "phone" && entries[0].answer == "yes" && entries[0].subject == "git push")
    #expect(entries[1].isUrgent && entries[1].fields["from"] == .string("a"))
    #expect(entries[2].kind == "somethingnew" && entries[2].truncated)
  }

  @Test func aFloatIsNotAnInteger() {
    let float = "{\"v\":1,\"seq\":3.7,\"at\":\"x\",\"kind\":\"mail\"}"
    let payload =
      "{\"type\":\"audit-page\",\"entries\":[\(float),\(entryJSON(2))],\"chain\":\(chainJSON())}"
    guard case .page(let entries, _, _)? = event(payload) else {
      Issue.record("not a page")
      return
    }
    #expect(entries.map(\.seq) == [2])
  }

  @Test func aBooleanIsNotANumberAndANumberIsNotABoolean() throws {
    let extra = ",\"duration_ms\":true,\"sandboxed\":1,\"exit_code\":0"
    let payload =
      "{\"type\":\"audit-page\",\"entries\":[\(entryJSON(1, extra: extra))],\"chain\":\(chainJSON())}"
    guard case .page(let entries, _, _)? = event(payload), let entry = entries.first else {
      Issue.record("not a page")
      return
    }
    #expect(entry.durationMs == nil && entry.sandboxed == nil)
    #expect(entry.exitCode == 0)
    #expect(entry.fields["duration_ms"] == .bool(true))
  }

  @Test func aValueSaysItsText() {
    #expect(AuditValue.string("a").text == "a" && AuditValue.int(3).text == "3")
    #expect(AuditValue.bool(true).text == "true" && AuditValue.null.text == "")
    #expect(AuditValue.object(["b": .int(1), "a": .string("x/y")]).text == #"{"a":"x/y","b":1}"#)
  }

  @Test func theSnapshotCarriesTheChainAlone() {
    let payload = "{\"type\":\"audit\",\"chain\":\(chainJSON(head: (12, "hh"), keptSeq: 5, keptPrev: "pp"))}"
    guard case .snapshot(let chain)? = event(payload) else {
      Issue.record("not a snapshot")
      return
    }
    #expect(chain.ok && chain.breaks.isEmpty)
    #expect(chain.head == .init(seq: 12, hash: "hh", at: longAgo))
    #expect(chain.firstKept == .init(seq: 5, prev: "pp", day: ""))
  }

  @Test func theHeadCarriesItsAtAndTheFirstKeptItsDay() {
    let found = chain(
      head: (12, "hh"), at: "2026-11-22 21:10:00+08:00", keptSeq: 5, keptPrev: "pp",
      keptDay: "2026-08-01")
    #expect(found.head?.at == "2026-11-22 21:10:00+08:00")
    #expect(found.firstKept?.day == "2026-08-01")
  }

  @Test func aChainWithoutAtOrDayStillDecodesWithThemEmpty() {
    let payload = #"{"type":"audit","chain":{"ok":true,"head":{"seq":3,"hash":"h"},"first_kept":{"seq":1,"prev":""},"breaks":[]}}"#
    guard case .snapshot(let found)? = event(payload) else {
      Issue.record("not a snapshot")
      return
    }
    #expect(found.head == .init(seq: 3, hash: "h", at: ""))
    #expect(found.firstKept == .init(seq: 1, prev: "", day: ""))
  }

  @Test func anEmptyLogHasNoHeadAndNothingTrimmedHasAnEmptyPrev() {
    let empty = chain(head: nil)
    #expect(empty.head == nil)
    #expect(empty.firstKept == .init(seq: 1, prev: ""))
  }

  @Test func theChainSaysWhereItBroke() {
    let broken = chain(ok: false, breaks: [(3, "mismatch"), (9, "torn"), (11, "gap")])
    #expect(!broken.ok)
    #expect(broken.breaks.map(\.seq) == [3, 9, 11])
    #expect(broken.breaks.map(\.isAlteration) == [true, false, true])
  }

  // MARK: The fixture

  /// `audit-session.jsonl` (fx-microprotocol's `docs/fixtures/`, copied): its down frames.
  private func fixtureFrames() throws -> [String] {
    let url = try #require(
      Bundle.module.url(
        forResource: "audit-session", withExtension: "jsonl", subdirectory: "Fixtures"))
    return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").compactMap { line in
      let object = try #require(
        JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
      guard object["dir"] as? String == "down", let wire = object["wire"] else { return nil }
      let data = try JSONSerialization.data(
        withJSONObject: wire, options: [.sortedKeys, .withoutEscapingSlashes])
      return String(decoding: data, as: UTF8.self)
    }
  }

  @Test func everyFrameOfTheFixtureDecodesAndItsChainVerifies() throws {
    let frames = try fixtureFrames().compactMap { event($0) }
    #expect(frames.count == 16)
    var kinds: [String] = []
    var anchor = AuditAnchor()
    let now = try #require(ISO8601DateFormatter().date(from: "2026-11-22T21:11:00+08:00"))
    for frame in frames {
      if case .refused(let kind, let detail) = frame {
        #expect(frame.chain == nil, "an audit-error carries no chain")
        kinds.append("refused \(kind) \(detail.isEmpty ? "-" : "text")")
        continue
      }
      let chain = try #require(frame.chain, "every other frame carries the chain")
      #expect(chain.ok && chain.breaks.isEmpty)
      #expect(chain.firstKept == .init(seq: 1, prev: "", day: ""))
      #expect(try #require(chain.head).at.hasPrefix("2026-11-22 21:"))
      if case .snapshot = frame, chain.carriesNano {
        anchor = AuditAnchor()  // a second attach: another watcher, with an anchor of its own
      }
      #expect(anchor.accept(chain: chain, day: "2026-11-22", now: now).isEmpty)
      switch frame {
      case .snapshot: kinds.append(chain.carriesNano ? "audit nano_seq \(chain.nanoSeq ?? -1)" : "audit")
      case .nano: kinds.append("nano \(chain.nanoSeq ?? -1)")
      case .page(let entries, _, _): kinds.append("page \(entries.map(\.seq))")
      case .appended(let entries, _): kinds.append("appended \(entries.map(\.seq))")
      case .hashes(let hashes, _): kinds.append("hashes \(hashes.map(\.seq))")
      case .seen(let chain): kinds.append("seen \(chain.seen)/\(chain.unseen)")
      case .refused: break
      case .unknown: kinds.append("unknown")
      }
    }
    #expect(
      kinds == [
        "audit", "page [7, 6]", "page [4, 3]", "appended [8]", "hashes [3, 8, 99]",
        "refused query text", "refused verify text", "refused notified text", "seen 8/0",
        "refused seen text", "appended []", "page [8, 1]", "audit nano_seq 0", "nano 2",
        "refused nano text", "refused nano text",
      ])
    #expect(anchor.hash(at: 8) == "738d10a95c4c3a2d793fd500f153cd4f9b6e30a18f134843fb46e48932187099")
  }

  @Test func theFixturesHashesAreCheckedAgainstTheAnchor() throws {
    let frames = try fixtureFrames().compactMap { event($0) }
    guard case .hashes(let hashes, let chain)? = frames.first(where: {
      if case .hashes = $0 { true } else { false }
    }) else {
      Issue.record("no hashes frame")
      return
    }
    #expect(hashes.map(\.hash) == [
      "ed39f86130886ae128174c7295b836265a73c06b43f34dcdb4d29f8d2558fb7b",
      "738d10a95c4c3a2d793fd500f153cd4f9b6e30a18f134843fb46e48932187099", nil,
    ])
    var anchor = AuditAnchor()
    anchor.observe(chain, day: "2026-11-22")
    let now = Date(timeIntervalSince1970: 1_795_000_000)
    // The anchor holds seq 8 only: the answer for it matches, and the seqs it holds nothing
    // for (3, and the one that never was) raise nothing.
    #expect(anchor.check(hashes: hashes, chain: chain, asked: [3, 8, 99], now: now).isEmpty)
  }

  @Test func anAuditErrorNamesTheRequestAndKeepsTheDetailAsItIs() {
    #expect(
      event(#"{"type":"audit-error","kind":"query","detail":"until is not a date-time"}"#)
        == .refused(kind: .query, detail: "until is not a date-time"))
    #expect(
      event(#"{"type":"audit-error","kind":"follow","detail":""}"#)
        == .refused(kind: .follow, detail: ""))
    #expect(
      event(#"{"type":"audit-error","kind":"verify"}"#) == .refused(kind: .verify, detail: ""),
      "a missing detail is empty")
    // A kind a newer harness adds is kept as sent; no kind at all is no frame.
    #expect(
      event(#"{"type":"audit-error","kind":"export","detail":"x"}"#)
        == .refused(kind: .other("export"), detail: "x"))
    #expect(event(#"{"type":"audit-error","detail":"x"}"#) == .unknown(type: "audit-error"))
    #expect(event(#"{"type":"audit-error","kind":"query","detail":"x"}"#)?.chain == nil)
  }

  @Test func aPageHasItsEntriesNewestFirstAndACursor() {
    guard case .page(let entries, let next, let chain)? = event(pageJSON([9, 8, 7], next: 7)) else {
      Issue.record("not a page")
      return
    }
    #expect(entries.map(\.seq) == [9, 8, 7] && next == 7 && chain.head?.seq == 7)
    guard case .page(_, let last, _)? = event(pageJSON([2, 1])) else {
      Issue.record("not a page")
      return
    }
    #expect(last == nil, "the last page has no cursor")
  }

  @Test func theHashesComeInTheOrderAskedAndNullMeansNoEntry() {
    let payload =
      "{\"type\":\"audit-hashes\",\"hashes\":[{\"seq\":9,\"hash\":\"h9\"},{\"seq\":2,\"hash\":null}],\"chain\":\(chainJSON())}"
    guard case .hashes(let hashes, _)? = event(payload) else {
      Issue.record("not hashes")
      return
    }
    #expect(hashes == [AuditHash(seq: 9, hash: "h9"), AuditHash(seq: 2, hash: nil)])
  }

  @Test func anEntryThatDoesntDecodeCostsOnlyItself() {
    let bad = "{\"v\":1,\"kind\":\"tool-call\"}"
    let payload =
      "{\"type\":\"audit-page\",\"entries\":[\(entryJSON(4)),\(bad),\(entryJSON(3))],\"chain\":\(chainJSON())}"
    guard case .page(let entries, _, _)? = event(payload) else {
      Issue.record("not a page")
      return
    }
    #expect(entries.map(\.seq) == [4, 3])
  }

  @Test func whatItDoesntKnowIsSkipped() {
    #expect(event("{\"type\":\"audit-future\",\"chain\":\(chainJSON())}") == .unknown(type: "audit-future"))
    #expect(event("{\"type\":\"audit-page\",\"entries\":[]}") == .unknown(type: "audit-page"), "no chain")
    #expect(event("{\"type\":\"audit-page\",\"chain\":\(chainJSON())}") == .unknown(type: "audit-page"), "no entries")
    #expect(event("{\"type\":\"audit-hashes\",\"chain\":\(chainJSON())}") == .unknown(type: "audit-hashes"))
    #expect(event("{\"hello\":1}") == nil && event("junk") == nil)
    #expect(event("{\"type\":\"audit-future\"}")?.chain == nil)
  }

  // MARK: Inputs

  @Test func aQueryAsksForAPageOfTheFilter() {
    #expect(
      HarnessAuditInput.query(filter: AuditFilter()).payload
        == #"{"filter":{},"limit":200,"type":"audit-query"}"#)
    let filter = AuditFilter(
      agents: ["arch/designer-3"], kinds: ["tool-call", "approval"], sandboxed: false,
      since: "2026-11-22 00:00:00+08:00", text: "push")
    #expect(
      HarnessAuditInput.query(filter: filter, before: 90, limit: 50).payload
        == #"{"before":90,"filter":{"agents":["arch/designer-3"],"kinds":["tool-call","approval"],"sandboxed":false,"since":"2026-11-22 00:00:00+08:00","text":"push"},"limit":50,"type":"audit-query"}"#
    )
  }

  @Test func aBlankTextAndEmptyListsAreLeftOut() {
    let filter = AuditFilter(agents: [], text: "  ")
    #expect(filter.isEmpty == false, "blank text is still a set field of the value")
    #expect(
      HarnessAuditInput.follow(filter: filter).payload
        == #"{"filter":{},"type":"audit-follow"}"#)
    #expect(AuditFilter().isEmpty)
  }

  @Test func verifyAsksForTheSeqsInOrder() {
    #expect(
      HarnessAuditInput.verify(seqs: [9, 2, 5]).payload == #"{"seqs":[9,2,5],"type":"audit-verify"}"#)
  }
}

@Suite struct AuditAnchorTests {
  /// An anchor that has seen heads 5 (day one) and 9 (day two), with the first kept seq 1.
  private func seen() -> AuditAnchor {
    var anchor = AuditAnchor()
    anchor.observe(chain(head: (5, "h5")), day: "2026-11-21")
    anchor.observe(chain(head: (9, "h9")), day: "2026-11-22")
    return anchor
  }

  @Test func itKeepsOneHeadPerDayAndAsksForThem() {
    var anchor = seen()
    #expect(anchor.seqsToVerify == [5, 9] && anchor.highestSeq == 9 && !anchor.isEmpty)
    #expect(anchor.hash(at: 9) == "h9" && anchor.hash(at: 7) == nil)
    anchor.observe(chain(head: (12, "h12")), day: "2026-11-22")
    #expect(anchor.seqsToVerify == [5, 12], "a later head replaces the day's")
    anchor.observe(chain(head: (10, "h10")), day: "2026-11-22")
    #expect(anchor.hash(at: 12) == "h12" && anchor.highestSeq == 12, "an older one does not")
    #expect(AuditAnchor().isEmpty && AuditAnchor().seqsToVerify.isEmpty)
  }

  @Test func aLogThatHoldsWhatWasSeenRaisesNothing() {
    let answers = [AuditHash(seq: 5, hash: "h5"), AuditHash(seq: 9, hash: "h9")]
    #expect(seen().check(hashes: answers, chain: chain(head: (14, "h14"))).isEmpty)
    #expect(seen().check(chain: chain(head: (9, "h9"))).isEmpty)
  }

  @Test func aChangedHashIsAnAlarm() {
    let answers = [AuditHash(seq: 5, hash: "h5"), AuditHash(seq: 9, hash: "other")]
    #expect(
      seen().check(hashes: answers, chain: chain(head: (14, "h14"))) == [.hashChanged(seq: 9)])
  }

  @Test func aMissingEntryIsAnAlarmOnlyWhereTheLogShouldKeepIt() {
    let answers = [AuditHash(seq: 5, hash: nil), AuditHash(seq: 9, hash: "h9")]
    #expect(
      seen().check(hashes: answers, chain: chain(head: (14, "h14"), keptSeq: 1))
        == [.entryMissing(seq: 5)])
    // Retention trimmed it: the first kept is past seq 5, so no entry there is expected.
    #expect(
      seen().check(hashes: answers, chain: chain(head: (14, "h14"), keptSeq: 8, keptPrev: "x"))
        .isEmpty)
  }

  @Test func aHeadBehindWhatWasSeenMeansTheLogStartedOver() {
    #expect(seen().check(chain: chain(head: (3, "n3"))) == [.logRestarted(seen: 9, head: 3)])
    #expect(seen().check(chain: chain(head: nil)) == [.logRestarted(seen: 9, head: 0)])
    #expect(AuditAnchor().check(chain: chain(head: nil)).isEmpty, "nothing seen, nothing lost")
  }

  @Test func theFirstKeptCantGoBackwardsOrBreakFromWhatWasSeen() {
    var anchor = seen()
    anchor.observe(chain(head: (9, "h9"), keptSeq: 4, keptPrev: "h3"), day: "2026-11-22")
    #expect(
      anchor.check(chain: chain(head: (9, "h9"), keptSeq: 2))
        == [.firstKeptBackwards(was: 4, now: 2)])
    // The anchor holds the head at seq 9, so a first kept of 10 must have `prev` "h9".
    #expect(anchor.check(chain: chain(head: (12, "h12"), keptSeq: 10, keptPrev: "h9")).isEmpty)
    #expect(
      anchor.check(chain: chain(head: (12, "h12"), keptSeq: 10, keptPrev: "zzz"))
        == [.firstKeptMismatch(seq: 10)])
  }

  @Test func theHarnessOwnBreaksAreAlarmsExceptATornLine() {
    let found = chain(ok: false, head: (9, "h9"), breaks: [(4, "mismatch"), (6, "torn"), (8, "gap")])
    #expect(
      seen().check(chain: found)
        == [.chainBroken(seq: 4, kind: "mismatch"), .chainBroken(seq: 8, kind: "gap")])
    #expect(seen().check(chain: chain(ok: true, head: (9, "h9"), breaks: [(6, "torn")])).isEmpty)
  }

  @Test func aChainThatIsNotOkRaisesEvenWhenNoBreakNamesAnAlteration() {
    // A content edit that keeps every hash and `prev` shows only in `ok`.
    #expect(
      seen().check(chain: chain(ok: false, head: (9, "h9")))
        == [.chainBroken(seq: 9, kind: AuditChain.Break.unreported)])
    #expect(
      AuditAnchor().check(chain: chain(ok: false, head: nil))
        == [.chainBroken(seq: 0, kind: AuditChain.Break.unreported)], "even with nothing held")
    // Not ok with only a torn line named: the breaks' seqs are named.
    #expect(
      seen().check(chain: chain(ok: false, head: (9, "h9"), breaks: [(6, "torn")]))
        == [.chainBroken(seq: 6, kind: "torn")])
    // The alteration the breaks name is raised once, not again for `ok`.
    #expect(
      seen().check(chain: chain(ok: false, head: (9, "h9"), breaks: [(4, "mismatch")]))
        == [.chainBroken(seq: 4, kind: "mismatch")])
  }

  @Test func aBreakKindANewerHarnessAddsDecodesAndCountsAsAnAlteration() {
    let found = chain(ok: false, head: (9, "h9"), breaks: [(4, "unknown"), (5, "reordered")])
    #expect(found.breaks.map(\.kind) == ["unknown", "reordered"])
    #expect(found.breaks.map(\.isAlteration) == [true, true])
    #expect(
      seen().check(chain: found)
        == [.chainBroken(seq: 4, kind: "unknown"), .chainBroken(seq: 5, kind: "reordered")])
  }

  @Test func aFirstKeptMoreThanOnePastTheHeadMeansTheEndWasCutOff() {
    #expect(
      seen().check(chain: chain(head: (9, "h9"), keptSeq: 11, keptPrev: "x"))
        == [.firstKeptPastHead(kept: 11, head: 9)])
    #expect(
      seen().check(chain: chain(head: (9, "h9"), keptSeq: 10, keptPrev: "h9")).isEmpty,
      "one past is the head's own trimmed entry")
    #expect(AuditAlarm.firstKeptPastHead(kept: 11, head: 9).seq == 11)
    #expect(AuditAlarm.firstKeptPastHead(kept: 11, head: 9).message.contains("11"))
  }

  @Test func anAlarmNamesItsSeqAndSaysWhatHappened() {
    #expect(AuditAlarm.hashChanged(seq: 9).seq == 9)
    #expect(AuditAlarm.logRestarted(seen: 9, head: 3).seq == 3)
    #expect(AuditAlarm.firstKeptBackwards(was: 4, now: 2).seq == 2)
    #expect(AuditAlarm.chainBroken(seq: 8, kind: "gap").seq == 8)
    #expect(AuditAlarm.entryMissing(seq: 5).message.contains("5"))
    #expect(AuditAlarm.chainBroken(seq: 8, kind: "gap").message.contains("gap"))
  }

  @Test func aSeqTheAnswerLeavesOutCountsAsNoEntry() {
    let head = chain(head: (14, "h14"))
    #expect(
      seen().check(hashes: [], chain: head) == [.entryMissing(seq: 5), .entryMissing(seq: 9)],
      "an empty answer proves nothing")
    #expect(
      seen().check(hashes: [AuditHash(seq: 9, hash: "h9")], chain: head)
        == [.entryMissing(seq: 5)], "a dropped row")
    #expect(
      seen().check(hashes: [AuditHash(seq: 9, hash: "h9")], chain: head, asked: [9]).isEmpty,
      "only the seqs asked")
    #expect(
      seen().check(hashes: [AuditHash(seq: 77, hash: "x")], chain: head, asked: [9])
        == [.entryMissing(seq: 9)], "a row for a seq not asked is not an answer")
    // Trimmed away is fine: the first kept is past seq 5.
    #expect(
      seen().check(
        hashes: [AuditHash(seq: 9, hash: "h9")],
        chain: chain(head: (14, "h14"), keptSeq: 6, keptPrev: "h5")
      ).isEmpty)
  }

  @Test func acceptTakesTheChainOnlyWhenNothingWasRaised() {
    var anchor = seen()
    let raised = anchor.accept(
      hashes: [AuditHash(seq: 9, hash: "other")], chain: chain(head: (14, "h14")),
      day: "2026-11-23", asked: [9])
    #expect(raised == [.hashChanged(seq: 9)])
    #expect(anchor.heads == seen().heads && anchor.alarms == raised)
    #expect(anchor != seen(), "the alarm is part of what the anchor holds")
    // While alarmed, it takes in nothing: the evidence stays as it was.
    anchor.observe(chain(head: (30, "h30")), day: "2026-11-23")
    #expect(anchor.hash(at: 30) == nil && anchor.highestSeq == 9)

    var clean = seen()
    #expect(
      clean.accept(
        hashes: [AuditHash(seq: 5, hash: "h5"), AuditHash(seq: 9, hash: "h9")],
        chain: chain(head: (14, "h14")), day: "2026-11-23"
      ).isEmpty)
    #expect(clean.hash(at: 14) == "h14" && clean.highestSeq == 14 && clean.alarms.isEmpty)
    #expect(clean.accept(chain: chain(head: (3, "n3")), day: "2026-11-23").count == 1)
    #expect(clean.highestSeq == 14 && clean.alarms.count == 1)
  }

  @Test func theAlarmsAreKeptOnceAndSurviveTheStore() throws {
    var anchor = seen()
    anchor.raise([.hashChanged(seq: 9)])
    anchor.raise([.hashChanged(seq: 9), .entryMissing(seq: 5)])
    #expect(anchor.alarms == [.hashChanged(seq: 9), .entryMissing(seq: 5)])
    let data = try JSONEncoder().encode(anchor)
    #expect(try JSONDecoder().decode(AuditAnchor.self, from: data) == anchor)
    anchor.rebase(to: chain(head: (9, "h9")), day: "2026-11-22")
    #expect(anchor.alarms.isEmpty, "only a rebase clears them")
  }

  @Test func alarmsThatDontDecodeAreDamageNotNothing() {
    let text = #"{"highestSeq":4,"alarms":[{"fromANewerBuild":{"seq":1}}]}"#
    #expect(throws: (any Error).self) {
      try JSONDecoder().decode(AuditAnchor.self, from: Data(text.utf8))
    }
  }

  @Test func anOlderOrNewerFileIsNotTakenForDamaged() throws {
    let empty = try JSONDecoder().decode(AuditAnchor.self, from: Data("{}".utf8))
    #expect(empty == AuditAnchor())
    let text = #"{"highestSeq":4,"heads":{"2026-11-22":{"seq":4,"hash":"h4"}},"future":[1]}"#
    let decoded = try JSONDecoder().decode(AuditAnchor.self, from: Data(text.utf8))
    #expect(decoded.highestSeq == 4 && decoded.hash(at: 4) == "h4" && decoded.alarms.isEmpty)
  }

  @Test func aTrimmedFirstKeptDropsTheHeadsBeforeIt() {
    var anchor = seen()
    anchor.observe(chain(head: (12, "h12"), keptSeq: 8, keptPrev: "x"), day: "2026-11-22")
    #expect(anchor.seqsToVerify == [12] && anchor.firstKeptSeq == 8)
  }

  // MARK: A trim, judged by the heads' own `at`

  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  /// An `at` in the entries' form, `daysAgo` before `now`, in UTC.
  private func at(daysAgo: Double) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss'+00:00'"
    return formatter.string(from: now.addingTimeInterval(-daysAgo * 86_400))
  }

  /// An anchor that saw head 5 `old` days ago and head 9 `recent` days ago.
  private func seenAt(old: Double, recent: Double) -> AuditAnchor {
    var anchor = AuditAnchor()
    anchor.observe(chain(head: (5, "h5"), at: at(daysAgo: old)), day: "2026-08-01")
    anchor.observe(chain(head: (9, "h9"), at: at(daysAgo: recent)), day: "2026-11-22")
    return anchor
  }

  @Test func aHeadKeepsItsAtInTheAnchorAndTheStore() throws {
    let anchor = seenAt(old: 40, recent: 3)
    #expect(anchor.head(at: 9)?.at == at(daysAgo: 3))
    let data = try JSONEncoder().encode(anchor)
    let back = try JSONDecoder().decode(AuditAnchor.self, from: data)
    #expect(back.head(at: 9)?.at == at(daysAgo: 3))
    // A file from a build whose heads had no `at`: it loads, the `at` empty.
    let old = #"{"heads":{"2026-11-22":{"seq":4,"hash":"h4"}},"highestSeq":4,"alarms":[]}"#
    let decoded = try JSONDecoder().decode(AuditAnchor.self, from: Data(old.utf8))
    let head = try #require(decoded.head(at: 4))
    #expect(head == .init(seq: 4, hash: "h4", at: ""))
    #expect(decoded.mustBeKept(head, now: now), "no `at`: never taken for trimmed")
  }

  @Test func aHeadWithNoAtIsDatedByTheDayTheAnchorFiledItUnder() throws {
    // Heads saved without an `at` (an older harness, or an older anchor file): the key is the
    // UTC day the anchor itself filed them under.
    func old(_ day: String) throws -> AuditAnchor {
      let json = #"{"heads":{"\#(day)":{"seq":4,"hash":"h4"}},"highestSeq":4,"alarms":[]}"#
      return try JSONDecoder().decode(AuditAnchor.self, from: Data(json.utf8))
    }
    let trimmed = chain(head: (14, "h14"), keptSeq: 8, keptPrev: "x", keptDay: "2026-08-20")
    let gone = [AuditHash(seq: 4, hash: nil)]
    // Filed 90 days back (`now` is 2027-01-15), then a real trim passes it: no alarm.
    let longBack = try old("2026-10-17")
    #expect(longBack.check(chain: trimmed, now: now).isEmpty)
    #expect(longBack.check(hashes: gone, chain: trimmed, now: now).isEmpty)
    // Filed yesterday: a trim cannot have it, so its being gone is an alarm.
    let lately = try old("2027-01-14")
    #expect(lately.check(chain: trimmed, now: now) == [.entryMissing(seq: 4)])
    #expect(lately.check(hashes: gone, chain: trimmed, now: now) == [.entryMissing(seq: 4)])
    // Neither an `at` nor a day: recent.
    let head = AuditAnchor.Head(seq: 4, hash: "h4")
    #expect(lately.mustBeKept(head, now: now))
  }

  @Test func deletingEveryFileAndForgingATrimAlarms() {
    // The attack: every file deleted, a `trimmed` entry written whose first kept is past the
    // highest seq seen, with the day of a trim long ago. Both heads are recent.
    let anchor = seenAt(old: 20, recent: 3)
    let forged = chain(
      head: (10, "n10"), at: at(daysAgo: 0), keptSeq: 10, keptPrev: "h9", keptDay: "2026-08-01")
    #expect(
      anchor.check(chain: forged, now: now)
        == [.entryMissing(seq: 5), .entryMissing(seq: 9)], "the chain alone shows it")
    let answers = [AuditHash(seq: 5, hash: nil), AuditHash(seq: 9, hash: nil)]
    #expect(
      anchor.check(hashes: answers, chain: forged, now: now)
        == [.entryMissing(seq: 5), .entryMissing(seq: 9)], "and each is raised once")
  }

  @Test func aRealRetentionTrimAlarmsNothing() {
    // Head 5 is 95 days old, past retention: its file went. Head 9 is recent and is kept.
    let anchor = seenAt(old: 95, recent: 3)
    let trimmed = chain(
      head: (14, "h14"), at: at(daysAgo: 0), keptSeq: 8, keptPrev: "x", keptDay: "2026-08-20")
    #expect(anchor.check(chain: trimmed, now: now).isEmpty)
    let answers = [AuditHash(seq: 5, hash: nil), AuditHash(seq: 9, hash: "h9")]
    #expect(anchor.check(hashes: answers, chain: trimmed, now: now).isEmpty)
  }

  @Test func aHeadPastTheMarginMayHaveBeenTrimmedAndOneInsideItMayNot() {
    let trimmed = chain(
      head: (14, "h14"), at: at(daysAgo: 0), keptSeq: 8, keptPrev: "x", keptDay: "2026-08-20")
    let answers = [AuditHash(seq: 5, hash: nil), AuditHash(seq: 9, hash: "h9")]
    // 89 days old: older than 90 - 2 days, so a trim (the day's file named for it) may be
    // taking it: the margin is for the day's edge, and the alarm waits.
    #expect(
      seenAt(old: 89, recent: 3).check(hashes: answers, chain: trimmed, now: now).isEmpty)
    // 87 days old: a trim cannot have it yet, so its being gone is the alarm.
    #expect(
      seenAt(old: 87, recent: 3).check(hashes: answers, chain: trimmed, now: now)
        == [.entryMissing(seq: 5)])
    #expect(
      seenAt(old: 87, recent: 3).check(chain: trimmed, now: now) == [.entryMissing(seq: 5)])
  }

  @Test func theDayOfAFirstKeptIsNeverACheck() {
    // A forged day claims a trim that took everything; the stored `at` says otherwise.
    let anchor = seenAt(old: 20, recent: 3)
    let withDay = chain(
      head: (10, "n10"), at: at(daysAgo: 0), keptSeq: 10, keptPrev: "h9", keptDay: "2026-11-01")
    let without = chain(
      head: (10, "n10"), at: at(daysAgo: 0), keptSeq: 10, keptPrev: "h9", keptDay: "")
    #expect(anchor.check(chain: withDay, now: now) == anchor.check(chain: without, now: now))
    // And an honest trim is not alarmed whatever its day says.
    let honest = seenAt(old: 95, recent: 3)
    let day = chain(head: (14, "h14"), keptSeq: 8, keptPrev: "x", keptDay: "not a day")
    #expect(honest.check(chain: day, now: now).isEmpty)
  }

  @Test func rebaseStartsAgainFromTheChain() {
    var anchor = seen()
    anchor.rebase(to: chain(head: (3, "n3")), day: "2026-11-23")
    #expect(anchor.highestSeq == 3 && anchor.seqsToVerify == [3])
    #expect(anchor.check(chain: chain(head: (3, "n3"))).isEmpty)
  }

  @Test func theStoreRoundTripsAndATornFileIsNotAFreshOne() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      "audit-anchor-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = AuditAnchorStore(url: directory.appendingPathComponent("anchor.json"))
    #expect(try store.load().isEmpty, "no file is an empty anchor")
    let saved = seen()
    try store.save(saved)
    #expect(try store.load() == saved)
    try Data("{ not json".utf8).write(to: store.url)
    #expect(throws: (any Error).self) { try store.load() }
  }
}

#if canImport(Observation)
  @MainActor
  @Suite struct AuditSessionTests {
    @MainActor final class Sent { var payloads: [String] = [] }

    private let noon = ISO8601DateFormatter().date(from: "2026-11-22T12:00:00Z") ?? Date()

    private func makeSession(
      anchor: AuditAnchor = AuditAnchor(), connected: Bool = true
    ) -> (AuditSession, Sent, Saved) {
      let sent = Sent()
      let saved = Saved()
      let session = AuditSession(
        anchor: anchor, pageSize: 50, now: { self.noon },
        anchorChanged: { saved.anchors.append($0) })
      if connected { session.connect { sent.payloads.append($0) } }
      return (session, sent, saved)
    }

    @MainActor final class Saved { var anchors: [AuditAnchor] = [] }

    private func snapshotJSON(_ chain: String = chainJSON()) -> String {
      "{\"type\":\"audit\",\"chain\":\(chain)}"
    }

    @Test func showFollowsTheFilterThenAsksForTheNewestPage() {
      let (session, sent, _) = makeSession()
      let filter = AuditFilter(kinds: ["approval"])
      session.show(filter)
      #expect(
        sent.payloads == [
          #"{"filter":{"kinds":["approval"]},"type":"audit-follow"}"#,
          #"{"filter":{"kinds":["approval"]},"limit":50,"type":"audit-query"}"#,
        ])
      #expect(session.filter == filter && session.isLoading)
    }

    @Test func nothingIsSentWhileNotConnected() {
      let (session, sent, _) = makeSession(connected: false)
      session.show(AuditFilter())
      session.verify(seqs: [1])
      #expect(sent.payloads.isEmpty && !session.isLoading)
    }

    @Test func aPageFillsTheEntriesAndLoadMoreAsksForTheOlderOnes() {
      let (session, sent, _) = makeSession()
      #expect(!session.canLoadMore)
      session.show(AuditFilter())
      #expect(session.receive(payload: pageJSON([9, 8, 7], next: 7)))
      #expect(session.entries.map(\.seq) == [9, 8, 7] && session.next == 7 && !session.isLoading)
      #expect(session.canLoadMore)
      sent.payloads.removeAll()
      session.loadMore()
      #expect(
        sent.payloads == [#"{"before":7,"filter":{},"limit":50,"type":"audit-query"}"#])
      #expect(!session.canLoadMore, "one page at a time")
      #expect(session.receive(payload: pageJSON([6, 5])))
      #expect(session.entries.map(\.seq) == [9, 8, 7, 6, 5] && session.next == nil)
      #expect(!session.canLoadMore)
    }

    @Test func anAppendedEntryJoinsAtTheTopOnceItIsFollowedByThePage() {
      let (session, _, _) = makeSession()
      session.show(AuditFilter())
      let appended = "{\"type\":\"audit-appended\",\"entries\":[\(entryJSON(10))],\"chain\":\(chainJSON())}"
      session.receive(payload: appended)
      #expect(session.entries.isEmpty, "before the new filter's first page it may be the old follow's")
      session.receive(payload: pageJSON([9], next: 9))
      #expect(session.receive(payload: appended))
      #expect(session.entries.map(\.seq) == [10, 9])
      #expect(!session.receive(payload: appended), "the same entry again is no change")
      #expect(session.entries.count == 2)
    }

    @Test func aPageOfAnOlderFilterIsDroppedAfterTheFilterChanged() {
      let (session, _, _) = makeSession()
      session.show(AuditFilter(kinds: ["tool-call"]))
      session.show(AuditFilter(kinds: ["mail"]))
      session.receive(payload: pageJSON([30, 29], next: 29))
      #expect(session.entries.isEmpty && session.next == nil, "that was the first filter's")
      #expect(session.isLoading, "the second filter's page is still to come")
      session.receive(payload: pageJSON([20], next: nil))
      #expect(session.entries.map(\.seq) == [20] && !session.isLoading)
    }

    @Test func showingAgainForgetsTheEntries() {
      let (session, _, _) = makeSession()
      session.show(AuditFilter())
      session.receive(payload: pageJSON([3, 2, 1]))
      session.show(AuditFilter(agents: ["a"]))
      #expect(session.entries.isEmpty && session.next == nil)
    }

    @Test func theSnapshotSetsTheChainAndSendsNothingWithoutAnAnchor() {
      let (session, sent, _) = makeSession()
      #expect(!session.hasSnapshot)
      #expect(session.receive(payload: snapshotJSON()))
      #expect(session.hasSnapshot && session.chain?.head?.seq == 7)
      #expect(sent.payloads.isEmpty && session.alarms.isEmpty)
    }

    @Test func aFrameItDoesntKnowIsNotItsBusiness() {
      let (session, _, _) = makeSession()
      #expect(!session.receive(payload: "{\"type\":\"future\",\"chain\":\(chainJSON())}"))
      #expect(!session.receive(payload: "junk"))
      #expect(session.chain == nil && !session.hasSnapshot)
    }

    @Test func aReconnectAsksForTheHashesTheAnchorHoldsAndChecksTheAnswer() {
      var held = AuditAnchor()
      held.observe(chain(head: (5, "h5")), day: "2026-11-20")
      held.observe(chain(head: (6, "h6")), day: "2026-11-21")
      let (session, sent, saved) = makeSession(anchor: held)
      session.receive(payload: snapshotJSON(chainJSON(head: (9, "h9"))))
      #expect(sent.payloads == [#"{"seqs":[5,6],"type":"audit-verify"}"#])
      // Frames between the ask and the answer don't move what is being checked.
      session.receive(payload: pageJSON([9], chain: chainJSON(head: (9, "h9"))))
      #expect(session.anchor == held && saved.anchors.isEmpty)
      // A second snapshot on the same connection doesn't ask again.
      session.receive(payload: snapshotJSON(chainJSON(head: (9, "h9"))))
      #expect(sent.payloads.count == 1)
      let answer =
        "{\"type\":\"audit-hashes\",\"hashes\":[{\"seq\":5,\"hash\":\"h5\"},{\"seq\":6,\"hash\":\"h6\"}],\"chain\":\(chainJSON(head: (9, "h9")))}"
      session.receive(payload: answer)
      #expect(session.alarms.isEmpty)
      #expect(session.anchor.hash(at: 9) == "h9", "the verified chain is now what the anchor holds")
      #expect(saved.anchors.last == session.anchor)
    }

    private func refusedJSON(_ kind: String, _ detail: String = "the harness's words") -> String {
      "{\"type\":\"audit-error\",\"kind\":\"\(kind)\",\"detail\":\"\(detail)\"}"
    }

    @Test func aRefusedQueryEndsItsWaitAndShowsTheHarnessWords() {
      let (session, sent, _) = makeSession()
      session.show(AuditFilter(until: "2026-13-45"))
      #expect(session.isLoading)
      #expect(session.receive(payload: refusedJSON("query", "until is not a date-time")))
      #expect(!session.isLoading, "it stops waiting")
      #expect(
        session.refusal == AuditRefusal(kind: .query, detail: "until is not a date-time"))
      let asked = sent.payloads.count
      // The follow's entries no longer wait for a first page that isn't coming.
      session.receive(
        payload: "{\"type\":\"audit-appended\",\"entries\":[\(entryJSON(8))],\"chain\":\(chainJSON(head: (8, "h8")))}")
      #expect(session.entries.map(\.seq) == [8])
      #expect(sent.payloads.count == asked, "nothing is retried on its own")
      // The next request clears it.
      session.show(AuditFilter())
      #expect(session.refusal == nil)
    }

    @Test func aRefusedQueryIsTheOldestOneWaitedFor() {
      let (session, _, _) = makeSession()
      session.show(AuditFilter(kinds: ["a"]))
      session.show(AuditFilter(kinds: ["b"]))
      // The harness answers in order: the refusal is a's, and b's page is still to come.
      session.receive(payload: refusedJSON("query"))
      #expect(session.isLoading)
      session.receive(payload: pageJSON([3]))
      #expect(!session.isLoading && session.entries.map(\.seq) == [3], "b's page is kept")
    }

    @Test func aRefusedMoreDoesNotCostTheNewFilterItsFirstPage() {
      let (session, _, _) = makeSession()
      session.show(AuditFilter(kinds: ["a"]))
      session.receive(payload: pageJSON([9], next: 9))
      session.loadMore()
      session.show(AuditFilter(kinds: ["b"]))
      // a's "more" is refused (the oldest), then b's page arrives and its appends flow.
      session.receive(payload: refusedJSON("query"))
      #expect(session.isLoading, "b's first page is still waited for")
      session.receive(payload: pageJSON([5]))
      #expect(session.entries.map(\.seq) == [5])
      session.receive(
        payload: "{\"type\":\"audit-appended\",\"entries\":[\(entryJSON(6))],\"chain\":\(chainJSON(head: (8, "h8")))}")
      #expect(session.entries.map(\.seq) == [6, 5])
    }

    @Test func aRefusedVerifyEndsTheWaitButTheAnchorTakesNothingInUntilOneIsAnswered() {
      var held = AuditAnchor()
      held.observe(chain(head: (5, "h5")), day: "2026-11-20")
      held.observe(chain(head: (6, "h6")), day: "2026-11-22")
      let (session, sent, saved) = makeSession(anchor: held)
      session.receive(payload: snapshotJSON(chainJSON(head: (9, "h9"))))
      #expect(sent.payloads == [#"{"seqs":[5,6],"type":"audit-verify"}"#])
      session.receive(payload: refusedJSON("verify", "the audit log is off on this host"))
      #expect(
        session.refusal
          == AuditRefusal(kind: .verify, detail: "the audit log is off on this host"))
      #expect(session.isUnverified)
      #expect(sent.payloads.count == 1, "no retry")
      // The chains still go through the rules, but nothing is taken in: today's held head is
      // not overwritten before its hash was ever compared.
      session.receive(payload: pageJSON([9], chain: chainJSON(head: (9, "h9"))))
      #expect(session.anchor == held && saved.anchors.isEmpty)
      #expect(session.anchor.hash(at: 6) == "h6" && session.anchor.hash(at: 9) == nil)
      session.receive(payload: pageJSON([2], chain: chainJSON(head: (3, "n3"))))
      #expect(session.alarms == [.logRestarted(seen: 6, head: 3)], "a bad chain still raises")
    }

    @Test func theNextConnectionVerifiesAgainAndAnAnsweredVerifyFreesTheAnchor() {
      var held = AuditAnchor()
      held.observe(chain(head: (5, "h5")), day: "2026-11-20")
      let (session, sent, _) = makeSession(anchor: held)
      session.receive(payload: snapshotJSON(chainJSON(head: (9, "h9"))))
      session.receive(payload: refusedJSON("verify"))
      #expect(session.isUnverified)
      // A new verify, answered for what the anchor holds, frees it.
      session.verify(seqs: [5])
      session.receive(
        payload: "{\"type\":\"audit-hashes\",\"hashes\":[{\"seq\":5,\"hash\":\"h5\"}],\"chain\":\(chainJSON(head: (9, "h9")))}")
      #expect(!session.isUnverified && session.anchor.hash(at: 9) == "h9")
      // And a new connection starts again from verified.
      session.receive(payload: refusedJSON("verify"))
      #expect(session.isUnverified)
      session.connect { sent.payloads.append($0) }
      #expect(!session.isUnverified)
    }

    @Test func aRefusedFollowKeepsTheEarlierFollowAndDropsWhatItBrings() {
      let (session, _, saved) = makeSession()
      let first = AuditFilter(kinds: ["approval"])
      session.show(first)
      #expect(session.followFilter == first)
      session.receive(payload: pageJSON([7], chain: chainJSON(head: (7, "h7"))))
      let second = AuditFilter(kinds: ["tool-call"])
      session.show(second)
      #expect(session.followFilter == second && session.filter == second)
      let loading = session.isLoading
      session.receive(payload: refusedJSON("follow", ""))
      #expect(session.refusal == AuditRefusal(kind: .follow, detail: ""))
      #expect(session.followFilter == first, "the earlier follow still runs")
      #expect(session.filter == second, "the shown filter is the asked one")
      #expect(session.isLoading == loading)
      #expect(saved.anchors.count == 1, "only the first page's chain was taken in")
      // What the earlier follow brings isn't of the filter shown: not merged.
      session.receive(payload: pageJSON([6], chain: chainJSON(head: (7, "h7"))))
      session.receive(
        payload: "{\"type\":\"audit-appended\",\"entries\":[\(entryJSON(8))],\"chain\":\(chainJSON(head: (8, "h8")))}")
      #expect(!session.entries.map(\.seq).contains(8))
      session.reset()
      #expect(session.refusal == nil)
    }

    @Test func aFollowRefusalBelongsToTheOldestFollowNotYetAnswered() {
      let (session, _, _) = makeSession()
      let a = AuditFilter(kinds: ["approval"])
      let b = AuditFilter(kinds: ["tool-call"])
      let c = AuditFilter(kinds: ["error"])
      session.show(a)
      session.receive(payload: pageJSON([7], chain: chainJSON(head: (7, "h7"))))
      session.show(b)
      session.show(c)
      #expect(session.followFilter == c)
      session.receive(payload: refusedJSON("follow", ""))
      #expect(session.followFilter == c, "the refusal was of b's follow; c's is still asked")
      session.receive(payload: refusedJSON("follow", ""))
      #expect(session.followFilter == a, "now c's was refused too: back to the accepted one")
    }

    @Test func aFollowThatIsNotRefusedFollowsTheShownFilter() {
      let (session, _, _) = makeSession()
      session.show(AuditFilter(kinds: ["approval"]))
      session.receive(payload: pageJSON([7], chain: chainJSON(head: (7, "h7"))))
      session.receive(
        payload: "{\"type\":\"audit-appended\",\"entries\":[\(entryJSON(8))],\"chain\":\(chainJSON(head: (8, "h8")))}")
      #expect(session.entries.map(\.seq) == [8, 7])
      #expect(session.followFilter == session.filter)
    }

    @Test func aHashThatChangedRaisesAnAlarmAndLeavesTheAnchorAlone() {
      var held = AuditAnchor()
      held.observe(chain(head: (5, "h5")), day: "2026-11-21")
      let (session, _, saved) = makeSession(anchor: held)
      session.receive(payload: snapshotJSON(chainJSON(head: (9, "h9"))))
      let answer =
        "{\"type\":\"audit-hashes\",\"hashes\":[{\"seq\":5,\"hash\":\"forged\"}],\"chain\":\(chainJSON(head: (9, "h9")))}"
      #expect(session.receive(payload: answer))
      #expect(session.alarms == [.hashChanged(seq: 5)])
      #expect(session.anchor.heads == held.heads, "the forged answer is not taken in")
      #expect(saved.anchors.last?.alarms == [.hashChanged(seq: 5)], "the alarm is saved")
      // The same alarm is not added twice.
      session.receive(payload: answer)
      #expect(session.alarms == [.hashChanged(seq: 5)])
    }

    @Test func anAnswerThatLeavesTheSeqOutIsAnAlarm() {
      var held = AuditAnchor()
      held.observe(chain(head: (5, "h5")), day: "2026-11-21")
      let (session, _, _) = makeSession(anchor: held)
      session.receive(payload: snapshotJSON(chainJSON(head: (9, "h9"))))
      let answer = "{\"type\":\"audit-hashes\",\"hashes\":[],\"chain\":\(chainJSON(head: (9, "h9")))}"
      session.receive(payload: answer)
      #expect(session.alarms == [.entryMissing(seq: 5)])
    }

    @Test func aPageOrAnAppendRaisesWhatItsChainShows() {
      let (session, _, saved) = makeSession()
      session.receive(payload: snapshotJSON(chainJSON(head: (9, "h9"))))
      session.show(AuditFilter())
      let broken = chainJSON(ok: false, head: (10, "h10"), breaks: [(4, "mismatch")])
      session.receive(payload: pageJSON([10], chain: broken))
      #expect(session.alarms == [.chainBroken(seq: 4, kind: "mismatch")])
      let behind = chainJSON(head: (3, "n3"))
      let appended = "{\"type\":\"audit-appended\",\"entries\":[\(entryJSON(11))],\"chain\":\(behind)}"
      session.receive(payload: appended)
      // An alarm is already held: a lower head adds no line (132923); the held one warns.
      #expect(session.alarms == [.chainBroken(seq: 4, kind: "mismatch")])
      #expect(saved.anchors.last?.alarms == session.alarms)
    }

    @Test func afterAnAlarmTheAnchorMovesNoMoreAndTheAlarmSurvivesARelaunch() {
      var held = AuditAnchor()
      held.observe(chain(head: (5, "h5")), day: "2026-11-22")
      let (session, _, saved) = makeSession(anchor: held)
      session.receive(payload: snapshotJSON(chainJSON(head: (9, "h9"))))
      let forged =
        "{\"type\":\"audit-hashes\",\"hashes\":[{\"seq\":5,\"hash\":\"forged\"}],\"chain\":\(chainJSON(head: (9, "h9")))}"
      session.receive(payload: forged)
      // A later page with a newer head passes the chain's own rules, but moves nothing.
      session.show(AuditFilter())
      session.receive(payload: pageJSON([12], chain: chainJSON(head: (12, "h12"))))
      #expect(session.anchor.hash(at: 5) == "h5" && session.anchor.hash(at: 12) == nil)
      #expect(session.alarms == [.hashChanged(seq: 5)])
      // reset() doesn't clear them, and a session built from the saved anchor has them.
      session.reset()
      #expect(session.alarms == [.hashChanged(seq: 5)])
      let relaunched = AuditSession(anchor: saved.anchors.last ?? AuditAnchor())
      #expect(relaunched.alarms == [.hashChanged(seq: 5)])
      relaunched.receive(payload: snapshotJSON(chainJSON(head: (9, "h9"))))
      #expect(relaunched.anchor.hash(at: 5) == "h5", "still the evidence")
    }

    @Test func aLogThatStartedOverIsAlarmedAtTheSnapshot() {
      var held = AuditAnchor()
      held.observe(chain(head: (50, "h50")), day: "2026-11-21")
      let (session, _, _) = makeSession(anchor: held)
      session.receive(payload: snapshotJSON(chainJSON(head: (2, "n2"))))
      session.receive(payload: hashesJSON([(50, "h50")], head: (2, "n2")))
      #expect(session.alarms == [.logRestarted(seen: 50, head: 2)])
    }

    private func hashesJSON(_ hashes: [(Int, String)], head: (Int, String)) -> String {
      let list = hashes.map { "{\"seq\":\($0.0),\"hash\":\"\($0.1)\"}" }.joined(separator: ",")
      return "{\"type\":\"audit-hashes\",\"hashes\":[\(list)],\"chain\":\(chainJSON(head: head))}"
    }

    /// A session that has seen head 200 (anchor held 100 from an earlier day), connected.
    private func sessionAt200(
      timeout: Duration = .seconds(10), lines: Lines? = nil
    ) -> (AuditSession, Sent, Saved) {
      var held = AuditAnchor()
      held.observe(chain(head: (100, "h100")), day: "2026-11-21")
      let sent = Sent()
      let saved = Saved()
      let session = AuditSession(
        anchor: held, pageSize: 50, now: { self.noon }, confirmTimeout: timeout,
        logLine: { lines?.items.append("\($0.rawValue) \($1)") },
        anchorChanged: { saved.anchors.append($0) })
      session.connect { sent.payloads.append($0) }
      session.receive(payload: snapshotJSON(chainJSON(head: (200, "h200"))))
      session.receive(payload: hashesJSON([(100, "h100")], head: (200, "h200")))
      #expect(session.alarms.isEmpty && session.anchor.highestSeq == 200)
      sent.payloads = []
      return (session, sent, saved)
    }

    private let lateAppended =
      "{\"type\":\"audit-appended\",\"entries\":[],\"chain\":\(chainJSON(head: (150, "h150")))}"

    @Test func aFrameBehindTheHeadIsConfirmedAndNeverLatches() {
      let (session, sent, _) = sessionAt200()
      session.receive(payload: lateAppended)
      #expect(session.alarms.isEmpty && session.doubt != nil)
      #expect(sent.payloads == [#"{"seqs":[100,200],"type":"audit-verify"}"#])
      // The live answer agrees with what the phone holds, at the head it already saw.
      session.receive(
        payload: hashesJSON([(100, "h100"), (200, "h200")], head: (200, "h200")))
      #expect(session.alarms.isEmpty && session.doubt == nil)
      #expect(session.anchor.highestSeq == 200, "the late frame never moved it down")
    }

    @Test func aLateFrameThenAnAnswerThatLosesAnAnchoredSeqStillAlarms() {
      let (session, _, _) = sessionAt200()
      session.receive(payload: lateAppended)
      session.receive(payload: hashesJSON([(100, "h100")], head: (200, "h200")))
      #expect(session.alarms == [.entryMissing(seq: 200)])
    }

    @Test func aLogCutBackAlarmsWhenTheLiveAnswerStillShowsTheLowerHead() {
      let (session, _, saved) = sessionAt200()
      session.receive(payload: lateAppended)
      session.receive(
        payload: hashesJSON([(100, "h100"), (200, "h200")], head: (150, "h150")))
      #expect(session.alarms.contains(.logRestarted(seen: 200, head: 150)))
      #expect(saved.anchors.last?.alarms == session.alarms)
    }

    @Test func noAnswerWithinTheTimeoutRaisesTheAlarm() async throws {
      let (session, _, _) = sessionAt200(timeout: .milliseconds(20))
      session.receive(payload: lateAppended)
      #expect(session.alarms.isEmpty)
      try await Task.sleep(for: .milliseconds(300))
      #expect(session.alarms == [.logRestarted(seen: 200, head: 150)] && session.doubt == nil)
    }

    @Test func aRefusedConfirmRaisesTheAlarm() {
      let (session, _, _) = sessionAt200()
      session.receive(payload: lateAppended)
      session.receive(payload: refusedJSON("verify", "the audit log is off on this host"))
      #expect(session.alarms == [.logRestarted(seen: 200, head: 150)])
    }

    @Test func aDroppedConnectionDropsTheDoubtAndRaisesNothing() {
      let lines = Lines()
      let (session, _, _) = sessionAt200(lines: lines)
      session.receive(payload: lateAppended)
      session.disconnect()
      #expect(session.alarms.isEmpty && session.doubt == nil)
      #expect(
        lines.items.last
          == "info alarm dropped kind logRestarted seen 200 head 150 highest 200 frame-head none head-hash none frame timer settled disconnected"
      )
    }

    @Test func aResetDropsTheDoubtAndRaisesNothing() {
      let (session, _, _) = sessionAt200()
      session.receive(payload: lateAppended)
      session.reset()
      #expect(session.alarms.isEmpty && session.doubt == nil)
    }

    // 132923: an alarm the phone already holds (seen 200, head 150), on an anchor that
    // still holds the heads it verified.
    private func heldAt200() -> AuditAnchor {
      var held = AuditAnchor()
      held.observe(chain(head: (100, "h100")), day: "2026-11-21")
      held.observe(chain(head: (200, "h200")), day: "2026-11-22")
      held.raise([.logRestarted(seen: 200, head: 150)])
      return held
    }

    private func heldSession(_ held: AuditAnchor) -> (AuditSession, Sent, Saved) {
      let sent = Sent()
      let saved = Saved()
      let session = AuditSession(
        anchor: held, pageSize: 50, now: { self.noon },
        anchorChanged: { saved.anchors.append($0) })
      session.connect { sent.payloads.append($0) }
      return (session, sent, saved)
    }

    @Test func aLateFrameBelowTheHeadWhileAnAlarmIsHeldIsConfirmedNotAdded() {
      let (session, sent, _) = heldSession(heldAt200())
      let late120 =
        "{\"type\":\"audit-appended\",\"entries\":[],\"chain\":\(chainJSON(head: (120, "h120")))}"
      session.receive(payload: late120)
      #expect(session.alarms == [.logRestarted(seen: 200, head: 150)], "nothing added")
      #expect(session.doubt != nil)
      #expect(sent.payloads == [#"{"seqs":[100,200],"type":"audit-verify"}"#])
    }

    @Test func aRealCutWhileAnAlarmIsHeldStillAddsItsAlarm() {
      let (session, _, _) = heldSession(heldAt200())
      let late120 =
        "{\"type\":\"audit-appended\",\"entries\":[],\"chain\":\(chainJSON(head: (120, "h120")))}"
      session.receive(payload: late120)
      session.receive(
        payload: hashesJSON([(100, "h100"), (200, "h200")], head: (120, "h120")))
      #expect(session.alarms.contains(.logRestarted(seen: 200, head: 150)))
      #expect(session.alarms.contains(.logRestarted(seen: 200, head: 120)))
    }

    @Test func aLateFrameWhileHeldIsSettledByTheLiveAnswerAndTheStaleAlarmClears() {
      let (session, _, _) = heldSession(heldAt200())
      let late120 =
        "{\"type\":\"audit-appended\",\"entries\":[],\"chain\":\(chainJSON(head: (120, "h120")))}"
      session.receive(payload: late120)
      session.receive(
        payload: hashesJSON([(100, "h100"), (200, "h200")], head: (200, "h200")))
      #expect(session.doubt == nil && session.alarms.isEmpty)
    }

    @Test func aStaleRestartAlarmClearsWhenALiveAnswerMatchesTheStoredHashes() {
      let (session, sent, saved) = heldSession(heldAt200())
      session.receive(payload: snapshotJSON(chainJSON(head: (210, "h210"))))
      #expect(sent.payloads == [#"{"seqs":[100,200],"type":"audit-verify"}"#])
      session.receive(
        payload: hashesJSON([(100, "h100"), (200, "h200")], head: (210, "h210")))
      #expect(session.alarms.isEmpty)
      #expect(session.anchor.highestSeq == 210 && saved.anchors.last?.alarms.isEmpty == true)
    }

    @Test func aRestartAlarmStaysWhenTheStoredHashesDoNotMatch() {
      let (session, _, _) = heldSession(heldAt200())
      session.receive(payload: snapshotJSON(chainJSON(head: (210, "h210"))))
      session.receive(
        payload: hashesJSON([(100, "h100"), (200, "other")], head: (210, "h210")))
      #expect(session.alarms.contains(.logRestarted(seen: 200, head: 150)))
      #expect(session.alarms.contains(.hashChanged(seq: 200)))
    }

    @Test func aRestartAlarmStaysWhenTheLiveHeadIsStillLower() {
      let (session, _, _) = heldSession(heldAt200())
      session.receive(payload: snapshotJSON(chainJSON(head: (150, "h150"))))
      session.receive(
        payload: hashesJSON([(100, "h100"), (200, "h200")], head: (150, "h150")))
      #expect(session.alarms.contains(.logRestarted(seen: 200, head: 150)))
    }

    @Test func noOtherKindOfAlarmClearsOnALiveAnswer() {
      var held = heldAt200()
      held.raise([.hashChanged(seq: 5)])
      let (session, _, _) = heldSession(held)
      session.receive(payload: snapshotJSON(chainJSON(head: (210, "h210"))))
      session.receive(
        payload: hashesJSON([(100, "h100"), (200, "h200")], head: (210, "h210")))
      #expect(session.alarms.contains(.hashChanged(seq: 5)))
      #expect(session.alarms.contains(.logRestarted(seen: 200, head: 150)))
    }

    @Test func aLowerHeadWhileHeldWithNoWayToAskAddsNothing() {
      let (session, _, _) = heldSession(heldAt200())
      session.disconnect()
      let late120 =
        "{\"type\":\"audit-appended\",\"entries\":[],\"chain\":\(chainJSON(head: (120, "h120")))}"
      session.receive(payload: late120)
      #expect(session.alarms == [.logRestarted(seen: 200, head: 150)])
    }

    @MainActor final class Lines { var items: [String] = [] }

    @Test func aDoubtThatSettlesCleanLogsHeldThenSettled() {
      let lines = Lines()
      let (session, _, _) = sessionAt200(lines: lines)
      lines.items = []
      session.receive(payload: lateAppended)
      session.receive(
        payload: hashesJSON([(100, "h100"), (200, "h200")], head: (200, "h200")))
      #expect(
        lines.items == [
          "info alarm held kind logRestarted seen 200 head 150 highest 200 frame-head 150 head-hash h150 frame appended",
          "info alarm settled kind logRestarted seen 200 head 150 highest 200 frame-head 200 head-hash h200 frame hashes settled late-frame",
        ])
    }

    @Test func aTimedOutDoubtLogsTheRaisedAlarmFromTheTimer() async throws {
      let lines = Lines()
      let (session, _, _) = sessionAt200(timeout: .milliseconds(20), lines: lines)
      lines.items = []
      session.receive(payload: lateAppended)
      try await Task.sleep(for: .milliseconds(300))
      #expect(
        lines.items.last
          == "warning alarm raised kind logRestarted seen 200 head 150 highest 200 frame-head none head-hash none frame timer settled timed-out"
      )
      #expect(lines.items.count == 2)
    }

    @Test func aRefusedConfirmLogsTheRefusalAndTheRaisedAlarm() {
      let lines = Lines()
      let (session, _, _) = sessionAt200(lines: lines)
      lines.items = []
      session.receive(payload: lateAppended)
      session.receive(payload: refusedJSON("verify"))
      #expect(lines.items.contains("info audit request refused kind verify frame refused"))
      #expect(
        lines.items.last
          == "warning alarm raised kind logRestarted seen 200 head 150 highest 200 frame-head none head-hash none frame refused settled refused"
      )
    }

    @Test func aLowerHeadWithNoWayToAskLogsNoWayToAsk() {
      let lines = Lines()
      let (session, _, _) = sessionAt200(lines: lines)
      session.disconnect()
      lines.items = []
      session.receive(payload: lateAppended)
      #expect(
        lines.items == [
          "warning alarm raised kind logRestarted seen 200 head 150 highest 200 frame-head 150 head-hash h150 frame appended settled no-way-to-ask"
        ])
    }

    @Test func aChangedHashLogsOnceAndARepeatLogsNothingNew() {
      let lines = Lines()
      let (session, _, _) = sessionAt200(lines: lines)
      lines.items = []
      let forged = hashesJSON([(100, "forged"), (200, "h200")], head: (200, "h200"))
      session.receive(payload: forged)
      session.receive(payload: forged)
      #expect(
        lines.items == [
          "warning alarm raised kind hashChanged seq 100 highest 200 frame-head 200 head-hash h200 frame hashes settled direct"
        ])
    }

    @Test func aLowerHeadWithNoWayToAskRaisesAtOnce() {
      let (session, _, _) = sessionAt200()
      session.disconnect()
      session.receive(payload: lateAppended)
      #expect(session.alarms == [.logRestarted(seen: 200, head: 150)])
    }

    @Test func aForgedTrimOfRecentEntriesIsAlarmedAtTheSnapshotAndTheAnchorStaysPut() {
      var held = AuditAnchor()
      held.observe(chain(head: (50, "h50"), at: "2026-11-20 10:00:00+00:00"), day: "2026-11-20")
      let (session, _, _) = makeSession(anchor: held)
      // Everything deleted, and a `trimmed` entry says the log starts at 51.
      session.receive(
        payload: snapshotJSON(
          chainJSON(
            head: (51, "n51"), at: "2026-11-22 11:59:00+00:00", keptSeq: 51, keptPrev: "h50",
            keptDay: "2026-08-01")))
      #expect(session.alarms == [.entryMissing(seq: 50)])
      #expect(session.anchor.hash(at: 51) == nil && session.anchor.hash(at: 50) == "h50")
    }

    @Test func aRealTrimOfAnOldHeadIsNotAlarmedAtTheSnapshot() {
      var held = AuditAnchor()
      held.observe(chain(head: (50, "h50"), at: "2026-07-20 10:00:00+00:00"), day: "2026-07-20")
      let (session, _, _) = makeSession(anchor: held)
      session.receive(
        payload: snapshotJSON(
          chainJSON(
            head: (90, "h90"), at: "2026-11-22 11:59:00+00:00", keptSeq: 60, keptPrev: "x",
            keptDay: "2026-07-25")))
      #expect(session.alarms.isEmpty)
    }

    @Test func aFreshAnchorLearnsTheHeadsItSeesToday() {
      let (session, _, saved) = makeSession()
      session.receive(payload: snapshotJSON(chainJSON(head: (7, "h7"))))
      #expect(session.anchor.hash(at: 7) == "h7")
      #expect(session.anchor.heads.keys.sorted() == ["2026-11-22"], "the UTC day of `now`")
      #expect(saved.anchors.count == 1)
      let appended = "{\"type\":\"audit-appended\",\"entries\":[\(entryJSON(8))],\"chain\":\(chainJSON(head: (8, "h8")))}"
      session.receive(payload: appended)
      #expect(session.anchor.hash(at: 8) == "h8" && session.anchor.hash(at: 7) == nil)
    }

    @Test func acknowledgingClearsTheAlarmsAndStartsTheAnchorAgain() {
      var held = AuditAnchor()
      held.observe(chain(head: (50, "h50")), day: "2026-11-21")
      let (session, _, saved) = makeSession(anchor: held)
      session.receive(payload: snapshotJSON(chainJSON(head: (2, "n2"))))
      session.receive(payload: hashesJSON([(50, "h50")], head: (2, "n2")))
      #expect(!session.alarms.isEmpty)
      session.acknowledgeAlarms()
      #expect(session.alarms.isEmpty)
      #expect(session.anchor.highestSeq == 2 && saved.anchors.last == session.anchor)
    }

    @Test func acknowledgingWithNoChainChangesNothing() {
      var held = AuditAnchor()
      held.raise([.hashChanged(seq: 5)])
      let (session, _, saved) = makeSession(anchor: held)
      session.acknowledgeAlarms()
      #expect(session.alarms == [.hashChanged(seq: 5)] && saved.anchors.isEmpty)
    }

    @Test func resetForgetsTheLogButKeepsTheAnchor() {
      var held = AuditAnchor()
      held.observe(chain(head: (5, "h5")), day: "2026-11-21")
      let (session, _, _) = makeSession(anchor: held)
      session.show(AuditFilter())
      session.receive(payload: pageJSON([5, 4], next: 4))
      session.reset()
      #expect(session.entries.isEmpty && session.chain == nil && !session.hasSnapshot)
      #expect(!session.isLoading && session.anchor.hash(at: 5) == "h5", "the anchor stays")
    }
  }
#endif
