import Foundation
import MicroProtocol
import Testing

/// A call in full (fx-microprotocol 7.20.0's `tool-result` `output` and `output_bytes`,
/// `docs/tool-output.md`; item 131708): the wire, the transcript keeping each call's result,
/// live and replayed, and the `CallDetail` a pane draws.
@MainActor
struct CallDetailTests {
  private func banner(_ call: String = "c1") -> MicaMessage {
    .toolBanner(
      name: "RUN SHELL", args: "cargo test", attention: .plain, tool: "run-shell",
      arguments: ["command": .string("cargo test"), "timeout": .number(60)], call: call)
  }

  private func live() -> MicaTranscript {
    let t = MicaTranscript()
    t.started()
    return t
  }

  private func rowID(_ t: MicaTranscript) -> Int {
    t.entries.last(where: { if case .tool = $0.content { true } else { false } })!.id
  }

  @Test func theResultCarriesItsOutput() {
    #expect(
      MicaMessage(
        line: #"{"type":"tool-result","tool":"run-shell","ok":true,"summary":"exit code 0","call":"c1","output":"a\nb","output_bytes":9000}"#)
        == .toolResult(
          tool: "run-shell", ok: true, summary: "exit code 0", call: "c1", output: "a\nb",
          outputBytes: 9000))
    #expect(
      MicaMessage(line: #"{"type":"tool-result","tool":"t","ok":true,"summary":"","call":"c1"}"#)
        == .toolResult(tool: "t", ok: true, summary: "", call: "c1"),
      "an older MICA sends no output")
    #expect(
      MicaMessage(line: #"{"type":"tool-result","tool":"t","ok":true,"summary":"","output_bytes":-4}"#)
        == .toolResult(tool: "t", ok: true, summary: ""), "a negative length is none")
  }

  @Test func aRunningCallShowsItsOutputSoFar() throws {
    let t = live()
    t.apply(.message(banner()))
    t.apply(.message(.toolOutput(call: "c1", stream: .stdout, text: "Compiling\nBuilding\n")))
    let detail = try #require(t.callDetail(forEntry: rowID(t)))
    #expect(detail.running)
    #expect(detail.ok == nil)
    #expect(detail.name == "RUN SHELL" && detail.args == "cargo test")
    #expect(detail.output == "Compiling\nBuilding")
    #expect(detail.argumentLines == ["command: cargo test", "timeout: 60"])
  }

  @Test func anEndedCallShowsItsResultInPlaceOfTheLiveOutput() throws {
    let t = live()
    t.apply(.message(banner()))
    t.apply(.message(.toolOutput(call: "c1", stream: .stdout, text: "partial")))
    t.apply(
      .message(
        .toolResult(
          tool: "run-shell", ok: false, summary: "exit code 2", call: "c1", output: "head\n[... 5 bytes left out ...]\ntail",
          outputBytes: 9000)))
    let detail = try #require(t.callDetail(forEntry: rowID(t)))
    #expect(!detail.running)
    #expect(detail.ok == false)
    #expect(detail.summary == "exit code 2")
    #expect(detail.output.hasPrefix("head") && detail.output.hasSuffix("tail"))
    #expect(detail.outputBytes == 9000)
    #expect(detail.cutNote == "9,000 bytes in all; the middle is left out")
  }

  @Test func aWholeResultHasNoCutNote() throws {
    let t = live()
    t.apply(.message(banner()))
    t.apply(.message(.toolResult(tool: "run-shell", ok: true, summary: "", call: "c1", output: "done")))
    let detail = try #require(t.callDetail(forEntry: rowID(t)))
    #expect(detail.cutNote == nil)
    #expect(detail.output == "done")
  }

  @Test func eachCallKeepsItsOwnResult() throws {
    let t = live()
    t.apply(.message(banner("c1")))
    let first = rowID(t)
    t.apply(.message(.toolResult(tool: "run-shell", ok: true, summary: "", call: "c1", output: "one")))
    t.apply(.message(banner("c2")))
    let second = rowID(t)
    #expect(t.callDetail(forEntry: first)?.output == "one")
    #expect(t.callDetail(forEntry: second)?.running == true)
    #expect(t.latestCall?.entryID == second)
  }

  @Test func aRowThatIsNotAToolHasNoDetail() {
    let t = live()
    t.apply(.message(.answer(text: "hi")))
    #expect(t.callDetail(forEntry: t.entries[0].id) == nil)
    #expect(t.latestCall == nil)
  }

  @Test func aClearForgetsTheResults() {
    let t = live()
    t.apply(.message(banner()))
    t.apply(.message(.toolResult(tool: "run-shell", ok: true, summary: "", call: "c1", output: "x")))
    t.clear()
    #expect(t.callResults.isEmpty)
  }

  /// Item 140641 (S1, S2): the index follows every change to `entries`, so the lookups
  /// agree with a linear scan after each step.
  @Test func theLookupsAgreeWithALinearScanAfterEveryKindOfChange() throws {
    let t = live()
    func check() {
      let scanned = t.entries.last(where: { if case .tool = $0.content { true } else { false } })?.id
      #expect(t.latestToolEntryID == scanned)
      #expect(t.latestCall?.entryID == scanned)
      for entry in t.entries {
        let isTool: Bool
        if case .tool = entry.content { isTool = true } else { isTool = false }
        #expect((t.callDetail(forEntry: entry.id) != nil) == isTool)
        #expect((t.callState(forEntry: entry.id) != nil) == isTool)
        if isTool, let detail = t.callDetail(forEntry: entry.id),
          let state = t.callState(forEntry: entry.id)
        {
          #expect(detail.running == state.running && detail.ok == state.ok)
        }
      }
    }
    check()
    t.apply(.message(banner("c1")))
    check()
    t.apply(.message(.answer(text: "hi")))
    check()
    t.apply(.message(.toolResult(tool: "run-shell", ok: true, summary: "", call: "c1", output: "x")))
    check()
    t.apply(.message(banner("c2")))
    check()
    #expect(t.callState(forEntry: t.latestToolEntryID!)?.running == true)
    t.apply(.message(.toolResult(tool: "run-shell", ok: false, summary: "", call: "c2", output: "y")))
    check()
    #expect(t.callState(forEntry: t.latestToolEntryID!)?.ok == false)
    // insert in the middle: the echo's chip goes right after the sent line's row, above the
    // tool rows drawn since
    let prompt = MicaMessage.prompt(percent: 1, provider: "p", conversation: "c")
    t.apply(.message(prompt))
    _ = t.submit("go")
    t.apply(.message(banner("c3")))
    check()
    let before = t.entries.count
    t.apply(
      .message(
        .entry(
          MicaRecordEntry(
            seq: 9, at: "", body: .user(text: "go\n\n[viewer: $/docs/c1.svg]\n[cwd: $/]")))))
    #expect(t.entries.count > before, "the chip was inserted")
    check()
    // remove by test: a refused line's row goes
    t.apply(.message(prompt))
    let refused = t.submit("later")
    #expect(t.entries.contains { $0.content == .submission("later") })
    check()
    t.refused(try #require(refused), message: "not now")
    #expect(!t.entries.contains { $0.content == .submission("later") })
    check()
    t.clear()
    check()
    #expect(t.latestToolEntryID == nil)
    // remove at an index: a second replay takes away the first one's omitted note
    for message: MicaMessage in [
      .hello(
        protocolVersion: 2, version: "1.70.0",
        features: [MicaFeature.replayRequests, MicaFeature.liveEntries]),
      .historyBegin(conversation: "2026-11-07-101010+1100", reason: .start),
      .history(MicaRecordEntry(seq: 5, at: "t", body: .user(text: "five"))),
      .historyDone(omitted: 4),
    ] {
      t.apply(.message(message))
    }
    t.apply(.message(banner("c4")))
    check()
    _ = t.requestEarlier()
    t.apply(.message(.historyBegin(conversation: "2026-11-07-101010+1100", reason: .more)))
    t.apply(.message(.history(MicaRecordEntry(seq: 4, at: "t", body: .user(text: "four")))))
    t.apply(.message(.historyDone(omitted: 3)))
    check()
    #expect(t.latestToolEntryID != nil)
  }

  /// The positions shift when rows go from the front (a trim) or arrive at the front (an
  /// earlier replay): the index must follow, or a lookup lands on the wrong row.
  @Test func theIndexFollowsATrimAndAPrepend() throws {
    let t = live()
    for message: MicaMessage in [
      .hello(
        protocolVersion: 2, version: "1.70.0",
        features: [MicaFeature.replayRequests, MicaFeature.liveEntries]),
      .historyBegin(conversation: "2026-11-07-101010+1100", reason: .start),
      .history(MicaRecordEntry(seq: 5, at: "t", body: .user(text: "five"))),
      .historyDone(omitted: 4),
    ] {
      t.apply(.message(message))
    }
    t.apply(.message(banner("c1")))
    let row = rowID(t)
    #expect(t.callDetail(forEntry: row)?.running == true)
    _ = t.requestEarlier()
    t.apply(.message(.historyBegin(conversation: "2026-11-07-101010+1100", reason: .more)))
    for seq in 1...4 {
      t.apply(.message(.history(MicaRecordEntry(seq: seq, at: "t", body: .user(text: "\(seq)")))))
    }
    t.apply(.message(.historyDone(omitted: 0)))
    #expect(t.entries.firstIndex { $0.id == row }! > 4, "rows now sit above the tool row")
    #expect(t.callDetail(forEntry: row)?.entryID == row, "after a prepend")
    #expect(t.latestToolEntryID == row)
    t.trimEarlier(to: 1)
    #expect(t.callDetail(forEntry: row)?.entryID == row, "after a trim")
    #expect(t.callState(forEntry: row)?.running == true)
    #expect(t.callState(forEntry: t.entries[0].id) == nil || t.entries[0].id == row)
  }

  // MARK: replay

  private func replay(_ entries: [MicaRecordEntry]) -> MicaTranscript {
    let t = MicaTranscript()
    t.started()
    t.apply(.message(.historyBegin(conversation: "c", reason: .start)))
    for entry in entries { t.apply(.message(.history(entry))) }
    t.apply(.message(.historyDone(omitted: 0)))
    return t
  }

  @Test func aReplayedCallKeepsItsRecordedResult() throws {
    let call = MicaRecordEntry(
      seq: 1, at: "2026-12-02T10:00:00+11:00",
      body: .toolCall(callID: "c1", tool: "run-shell", arguments: ["command": .string("ls")]))
    let result = MicaRecordEntry(
      seq: 2, at: "2026-12-02T10:00:01+11:00", truncated: true, originalLengths: ["/content": 5000],
      body: .toolResult(callID: "c1", tool: "run-shell", ok: true, content: "a\nb", attachments: []))
    let t = replay([call, result])
    let detail = try #require(t.latestCall)
    #expect(!detail.running)
    #expect(detail.ok == true)
    #expect(detail.output == "a\nb")
    #expect(detail.outputBytes == 5000)
    #expect(detail.arguments?["command"] == .string("ls"))
  }

  @Test func aReplayedCallWithNoResultIsStillOpen() throws {
    let call = MicaRecordEntry(
      seq: 1, at: "2026-12-02T10:00:00+11:00",
      body: .toolCall(callID: "c1", tool: "run-shell", arguments: [:]))
    let t = replay([call])
    let detail = try #require(t.latestCall)
    #expect(detail.running)
    #expect(detail.ok == nil)
  }

  @Test func aResultWhoseCallIsBeforeTheWindowAttachesToNoRow() {
    let b = MicaRecordEntry(seq: 2, at: "2026-12-02T10:00:01+11:00", body: .toolCall(callID: "b", tool: "y", arguments: [:]))
    let early = MicaRecordEntry(
      seq: 3, at: "2026-12-02T10:00:02+11:00",
      body: .toolResult(callID: "gone", tool: "x", ok: true, content: "stray", attachments: []))
    let t = replay([b, early])
    #expect(t.latestCall?.output == "", "the stray output is not put on the last row")
  }

  @Test func aReplayedResultGoesToItsCallNotTheLastRow() throws {
    let a = MicaRecordEntry(seq: 1, at: "2026-12-02T10:00:00+11:00", body: .toolCall(callID: "a", tool: "x", arguments: [:]))
    let b = MicaRecordEntry(seq: 2, at: "2026-12-02T10:00:01+11:00", body: .toolCall(callID: "b", tool: "y", arguments: [:]))
    let ra = MicaRecordEntry(
      seq: 3, at: "2026-12-02T10:00:02+11:00",
      body: .toolResult(callID: "a", tool: "x", ok: true, content: "for a", attachments: []))
    let t = replay([a, b, ra])
    let rows = t.entries.filter { if case .tool = $0.content { true } else { false } }
    #expect(t.callDetail(forEntry: rows[0].id)?.output == "for a")
    #expect(t.callDetail(forEntry: rows[1].id)?.output == "")
  }
}
