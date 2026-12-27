import Foundation
import Testing

@testable import MicroProtocol

/// What a row shows on hover after a reload: its entry's time (`Entry.at`), and the turn's
/// usage line rebuilt from the `assistant` entries' `usage` (fx-microharness 3.19.0), the
/// same as a live turn's.
@MainActor
struct ReplayTimesTests {
  private static let t1 = "2026-11-26T08:00:00+08:00"
  private static let t2 = "2026-11-26T08:00:05+08:00"
  private static let t3 = "2026-11-26T08:00:09+08:00"
  private static let t4 = "2026-11-26T08:01:00+08:00"
  private static let t5 = "2026-11-26T08:01:07+08:00"

  private func date(_ at: String) -> Date { TurnUsage.date(fromRecordTime: at)! }

  private func user(_ seq: Int, _ at: String, _ text: String = "go") -> MicaRecordEntry {
    MicaRecordEntry(seq: seq, at: at, body: .user(text: text))
  }

  private func reply(
    _ seq: Int, _ at: String, _ text: String = "ok", calls: Int = 0, usage: MicaUsage? = nil
  ) -> MicaRecordEntry {
    MicaRecordEntry(seq: seq, at: at, body: .assistant(text: text, calls: calls), usage: usage)
  }

  private func replay(_ entries: [MicaRecordEntry], omitted: Int = 0) -> MicaTranscript {
    let t = MicaTranscript()
    t.started()
    t.apply(.message(.historyBegin(conversation: "c", reason: .start)))
    for entry in entries { t.apply(.message(.history(entry))) }
    t.apply(.message(.historyDone(omitted: omitted)))
    return t
  }

  // MARK: times

  @Test func aReplayedRowCarriesItsEntrysTime() {
    let t = replay([user(1, Self.t1), reply(2, Self.t2, "done")], omitted: 3)
    #expect(
      t.entries.map(\.content) == [
        .status(MicaReplay.omittedNote(3)), .submission("go"), .answer("done"), .historyEnd,
      ])
    #expect(
      t.entries.map(\.at).dropLast() == [nil, date(Self.t1), date(Self.t2)],
      "the omitted note has no time")
    #expect(t.entries.last?.at != nil, "the replay's end line is when it was resumed")
  }

  @Test func everyRowAnEntryDrawsTakesItsTime() {
    let call = MicaRecordEntry(
      seq: 2, at: Self.t2, body: .toolCall(callID: "c1", tool: "read-file", arguments: [:]))
    let result = MicaRecordEntry(
      seq: 3, at: Self.t3, body: .toolResult(callID: "c1", tool: "read-file", ok: false, content: "no", attachments: []))
    let notice = MicaRecordEntry(seq: 4, at: Self.t4, body: .notice(text: "careful", voice: .harness))
    let t = replay([user(1, Self.t1), call, result, notice])
    let rows = t.entries.filter { $0.content != .historyEnd }
    #expect(rows.count == 3, "the result is noted on the call's row")
    #expect(rows.map(\.at) == [date(Self.t1), date(Self.t2), date(Self.t4)])
  }

  @Test func aTimeThatIsNotADateTimeIsNone() {
    let t = replay([user(1, "yesterday")])
    #expect(t.entries.first?.at == nil)
  }

  @Test func anEarlierReplayAboveTheRowsCarriesTimesToo() {
    let t = replay([user(5, Self.t4)], omitted: 4)
    t.apply(.message(.historyBegin(conversation: "c", reason: .more)))
    t.apply(.message(.history(user(3, Self.t1, "three"))))
    t.apply(.message(.history(reply(4, Self.t2, "four"))))
    t.apply(.message(.historyDone(omitted: 2)))
    let timed = t.entries.filter { $0.content != .historyEnd }.compactMap { entry in
      entry.at.map { (entry.content, $0) }
    }
    #expect(timed.map(\.1) == [date(Self.t1), date(Self.t2), date(Self.t4)])
    #expect(timed.map(\.0) == [.submission("three"), .answer("four"), .submission("go")])
  }

  @Test func aLiveRowTakesItsEntrysTimeElseWhenItArrived() {
    let t = MicaTranscript()
    t.started()
    let arrival = date("2026-11-26T09:30:00+08:00")
    t.now = { arrival }
    t.apply(.message(.entry(user(1, Self.t1, "hello"))))
    t.apply(.message(.answer(text: "hi")))
    t.apply(.message(.notice(text: "heads up", voice: .plain, blankAfter: false, separate: false)))
    #expect(t.entries.map(\.at) == [date(Self.t1), arrival, arrival])
  }

  @Test func theTimeOfALiveEntryDoesNotLeakIntoTheNextRow() {
    let t = MicaTranscript()
    t.started()
    let arrival = date("2026-11-26T09:30:00+08:00")
    t.now = { arrival }
    t.apply(.message(.entry(user(1, Self.t1))))
    t.apply(.message(.answer(text: "later")))
    #expect(t.entries.last?.at == arrival)
  }

  // MARK: usage

  private let first = MicaUsage(input: 1_000, cacheRead: 400, output: 100, latencyMS: 2_500, ttftMS: 500)
  private let second = MicaUsage(input: 1_200, cacheRead: 800, output: 50, latencyMS: 1_500, ttftMS: 500)

  private func turnUsages(_ t: MicaTranscript) -> [TurnUsage] {
    t.entries.compactMap { if case .turnUsage(let usage) = $0.content { usage } else { nil } }
  }

  @Test func aReplayedTurnShowsTheSumOfItsRequestsWhereItEnds() {
    let call = MicaRecordEntry(
      seq: 3, at: Self.t3, body: .toolCall(callID: "c1", tool: "read-file", arguments: [:]))
    let t = replay([
      user(1, Self.t1), reply(2, Self.t2, "", calls: 1, usage: first), call,
      reply(4, Self.t4, "done", usage: second), user(5, Self.t5, "next"),
    ])
    let kinds = t.entries.map(\.content).map { content -> String in
      switch content {
      case .submission(let text): "user:\(text)"
      case .answer: "answer"
      case .tool: "tool"
      case .turnUsage: "usage"
      case .historyEnd: "end"
      default: "other"
      }
    }
    #expect(kinds == ["user:go", "tool", "answer", "usage", "user:next", "end"])
    let usage = turnUsages(t).first
    #expect(turnUsages(t).count == 1, "the second turn has none")
    #expect(usage?.requests == 2)
    #expect(usage?.input == 2_200)
    #expect(usage?.cacheRead == 1_200)
    #expect(usage?.output == 150)
    #expect(usage?.endedAt == date(Self.t4), "its last entry's time")
    #expect(t.entries.first { if case .turnUsage = $0.content { true } else { false } }?.at == date(Self.t4))
  }

  @Test func aTurnThatEndsTheReplayShowsItsUsageBeforeTheLine() {
    let t = replay([user(1, Self.t1), reply(2, Self.t2, usage: first)])
    #expect(
      t.entries.map(\.content).map { if case .turnUsage = $0 { "usage" } else { "x" } }
        == ["x", "x", "usage", "x"])
    #expect(t.entries.last?.content == .historyEnd)
  }

  @Test func noUsageDrawsNoLine() {
    // an older record, or the claude core: no entry has a `usage`
    let t = replay([user(1, Self.t1), reply(2, Self.t2), user(3, Self.t3), reply(4, Self.t4)])
    #expect(turnUsages(t).isEmpty)
  }

  @Test func aReplayedTurnsLineIsTheLiveTurnsLine() {
    let replayed = replay([user(1, Self.t1), reply(2, Self.t2, usage: first), reply(3, Self.t3, usage: second)])
    let live = MicaTranscript()
    live.started()
    live.apply(.message(.entry(user(1, Self.t1))))
    live.apply(.message(.usage(first)))
    live.apply(.message(.answer(text: "ok")))
    live.apply(.message(.usage(second)))
    live.apply(.message(.answer(text: "ok")))
    live.apply(.message(.entry(reply(3, Self.t3))))
    live.apply(.message(.prompt(percent: 1, provider: "p", conversation: "c")))
    let a = turnUsages(replayed)
    let b = turnUsages(live)
    #expect(a.count == 1 && b.count == 1)
    #expect(a.first?.summary == b.first?.summary)
    #expect(a.first?.requests == b.first?.requests)
  }

  @Test func aQueuedLineInTheMiddleOfATurnSplitsItsLine() {
    let t = replay([
      user(1, Self.t1), reply(2, Self.t2, usage: first), user(3, Self.t3, "queued"),
      reply(4, Self.t4, usage: second),
    ])
    let lines = turnUsages(t)
    #expect(lines.map(\.requests) == [1, 1])
    #expect(lines.map(\.output) == [100, 50])
  }

  @Test func aReplayThatEndsMidTurnAndTheLiveTurnAreTwoPartialLinesNotADoubleCount() {
    let t = replay([user(1, Self.t1), reply(2, Self.t2, usage: first)])
    t.apply(.message(.usage(second)))
    t.apply(.message(.answer(text: "more")))
    t.apply(.message(.prompt(percent: 1, provider: "p", conversation: "c")))
    let lines = turnUsages(t)
    #expect(lines.map(\.requests) == [1, 1], "the replayed request, then the one after the attach")
    #expect(lines.map(\.output) == [100, 50])
  }

  @Test func theLiveLineIsTimedWhenItsTurnEnded() {
    let t = MicaTranscript()
    t.started()
    t.apply(.message(.entry(user(1, Self.t1))))
    t.apply(.message(.usage(first)))
    t.apply(.message(.entry(reply(2, Self.t2))))
    t.apply(.message(.prompt(percent: 1, provider: "p", conversation: "c")))
    #expect(t.entries.last?.at == date(Self.t2))
  }

  // MARK: the record's usage

  private func decoded(_ json: String) throws -> MicaRecordEntry {
    let object = try #require(
      try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    return try #require(MicaRecordEntry(object: object))
  }

  @Test func anAssistantEntryCarriesItsRequestsUsage() throws {
    let entry = try decoded(
      """
      {"kind":"assistant","seq":2,"at":"\(Self.t2)","text":"ok","calls":0,
       "usage":{"input":1000,"cache_read":400,"cache_created":50,"cached":7,"output":100,
                "reasoning":20,"latency_ms":2500,"ttft_ms":500}}
      """)
    #expect(
      entry.usage
        == MicaUsage(
          input: 1000, cacheRead: 400, cacheCreated: 50, cached: 7, output: 100, reasoning: 20,
          latencyMS: 2500, ttftMS: 500))
    #expect(entry.body == .assistant(text: "ok", calls: 0), "the body is as before")
  }

  @Test func aFieldTheProviderDidNotReportIsAbsent() throws {
    let entry = try decoded(
      """
      {"kind":"assistant","seq":2,"at":"\(Self.t2)","text":"ok","calls":0,"usage":{"output":9,"input":"many"}}
      """)
    #expect(entry.usage == MicaUsage(output: 9))
  }

  @Test func noUsageIsNone() throws {
    let plain = try decoded(#"{"kind":"assistant","seq":2,"at":"\#(Self.t2)","text":"ok","calls":0}"#)
    #expect(plain.usage == nil, "an older record, or the claude core")
    let notAnObject = try decoded(
      #"{"kind":"assistant","seq":2,"at":"\#(Self.t2)","text":"ok","calls":0,"usage":3}"#)
    #expect(notAnObject.usage == nil)
  }

  @Test func onlyAnAssistantEntryHasUsage() throws {
    let user = try decoded(
      #"{"kind":"user","seq":1,"at":"\#(Self.t1)","text":"hi","usage":{"output":9}}"#)
    #expect(user.usage == nil)
  }
}
