import Foundation
import MicroProtocol
import Testing

/// Protocol version 2's replay against MICA's own fixtures: `Fixtures/v2/` is a copy of
/// fx-microharness's `docs/fixtures/` (the conversation record spec). The segments hold
/// record entries as MICA writes them; the replay streams are `{dir, wire}` lines as a
/// client receives them. Refresh the copy when MICA changes the fixtures.
struct RecordReplayTests {
  static func lines(_ name: String) throws -> [[String: Any]] {
    let text = try String(contentsOf: WireTests.fixture("v2/\(name)"), encoding: .utf8)
    return try text.split(separator: "\n").map { line in
      try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
    }
  }

  /// The outbound messages of a replay-stream fixture.
  static func stream(_ name: String) throws -> [MicaMessage] {
    try lines(name).filter { $0["dir"] as? String == "out" }.map { line in
      let wire = try #require(line["wire"] as? [String: Any])
      return try #require(MicaMessage(object: wire))
    }
  }

  /// The record entries of a segment fixture, its header skipped.
  static func segment(_ name: String) throws -> [MicaRecordEntry] {
    let all = try lines(name)
    #expect(all.first?["format"] as? String == "mica-conversation-segment")
    return try all.dropFirst().map { try #require(MicaRecordEntry(object: $0)) }
  }

  @Test(arguments: ["segment-short.jsonl", "segment-after-compaction.jsonl"])
  func everySegmentEntryDecodesToAKnownKind(_ name: String) throws {
    let entries = try Self.segment(name)
    #expect(entries.map(\.seq) == Array(1...entries.count), "gapless from 1")
    for entry in entries {
      if case .unknown(let kind) = entry.body { Issue.record("not decoded: \(kind) #\(entry.seq)") }
    }
  }

  @Test func segmentSpotChecks() throws {
    let entries = try Self.segment("segment-short.jsonl")
    #expect(
      entries[0].body == .session(mica: "1.57.0", core: "micro", provider: "anthropic-opus"))
    #expect(entries[2].body == .assistant(text: "", calls: 1), "`native` is not MACS's")
    #expect(
      entries[3].body
        == .toolCall(
          callID: "toolu_01A", tool: "run-shell",
          arguments: ["command": .string("grep -rln proxy crates/*/tests")]))
    #expect(entries[8].body == .retract(of: 7, reason: "the model produced no content"))
    #expect(
      entries[11].body
        == .shell(
          command: "git log --oneline -1", output: "4f2a9c1 proxy: retry once on a reset\n",
          code: 0, shared: true))
    #expect(entries[12].body.isHarnessNotice)
    guard case .toolCall(_, _, let arguments) = entries[15].body else {
      Issue.record("expected a tool call")
      return
    }
    #expect(arguments["timeout"] == .number(300))
    #expect(
      entries[16].body
        == .approval(
          callID: "toolu_01C",
          subject: "run-shell-unsandboxed: cargo test -p mica-agent --test proxy", answer: "y",
          approved: true))
  }

  @Test func aCompactionAndItsKeptCopies() throws {
    let entries = try Self.segment("segment-after-compaction.jsonl")
    guard case .compaction(let summary, let core, let kept, let pre, let post) = entries[0].body
    else {
      Issue.record("expected a compaction first")
      return
    }
    #expect(summary.hasPrefix("The human asked which tests cover the proxy."))
    #expect(core == "micro")
    #expect(pre == 41250 && post == 6120)
    #expect(!entries[0].kept, "the compaction's integer `kept` isn't the copy flag")
    #expect(entries[1...kept].allSatisfy { $0.kept })
    #expect(!entries[kept + 1].kept)
  }

  /// The uncapped replay: the whole segment arrives, `history-done` says nothing was left
  /// out, and the one long tool result arrives cut, its full length recorded.
  @Test func theFullReplay() throws {
    let messages = try Self.stream("replay-stream.jsonl")
    #expect(messages.first.map(Self.isHello(2)) == true)
    let replayed = messages.compactMap(\.historyEntry)
    #expect(!replayed.isEmpty)
    #expect(replayed.map(\.seq) == Array(1...replayed.count))
    #expect(messages.contains(.historyDone(omitted: 0)))
    let cut = replayed.filter(\.truncated)
    #expect(cut.count == 1)
    let lengths = try #require(cut.first?.originalLengths)
    #expect(lengths == ["/content": 7320])
    guard case .toolResult(_, _, _, let content, _, _) = cut.first?.body else {
      Issue.record("expected the cut entry to be a tool result")
      return
    }
    #expect(content.contains("bytes left out ...]"))
    #expect(content.utf8.count < 7320)
    try Self.expectHistoryThenDoneBeforeAnyPrompt(messages)
  }

  /// The capped replay starts at the turn's `assistant` entry, never mid-turn.
  @Test func theCappedReplay() throws {
    let messages = try Self.stream("replay-stream-capped.jsonl")
    let replayed = messages.compactMap(\.historyEntry)
    #expect(replayed.map(\.seq) == [15, 16, 17, 18, 19])
    #expect(replayed.first?.body == .assistant(text: "", calls: 1))
    #expect(messages.contains(.historyDone(omitted: 14)))
    try Self.expectHistoryThenDoneBeforeAnyPrompt(messages)
  }

  @Test func theDivider() throws {
    let messages = try Self.stream("divider.jsonl")
    // Short IDs on the wire: the slug when named, else the stamp's time.
    #expect(messages.contains(.conversationDivider(id: "tabs", fresh: false)))
    #expect(messages.contains(.conversationDivider(id: "093512", fresh: true)))
    // The stamp rides `conversation-changed` only: unique, and what a relaunch names.
    #expect(messages.contains(.conversationChanged(id: "tabs", stamp: "2026-10-29-090000+1100")))
    #expect(
      messages.contains(.conversationChanged(id: "093512", stamp: "2026-10-31-093512+1100")))
    // fx-microprotocol 1.70.0: each switch replays the conversation switched to, in a
    // bracket after the divider (a fresh one's is empty).
    #expect(messages.compactMap(\.historyEntry).map(\.seq) == [1, 2])
    #expect(
      messages.filter { if case .historyBegin = $0 { true } else { false } } == [
        .historyBegin(conversation: "2026-10-29-090000+1100", reason: .switch),
        .historyBegin(conversation: "2026-10-31-093512+1100", reason: .switch),
      ])
  }

  /// `replay-more`, `replay` and `entry` (fx-microprotocol 1.70.0), from `requests.jsonl`:
  /// tagged brackets of each reason, and live entries for a `$$` run and a submission.
  @Test func theRequests() throws {
    let messages = try Self.stream("requests.jsonl")
    #expect(
      messages.filter { if case .historyBegin = $0 { true } else { false } } == [
        .historyBegin(conversation: "2026-10-30-151200+1100", reason: .more, tag: "scroll-1"),
        .historyBegin(
          conversation: "2026-10-30-151200+1100", reason: .request, tag: "isoscope-2"),
      ])
    let live = messages.compactMap { if case .entry(let entry) = $0 { entry } else { nil } }
    #expect(live.map(\.seq) == [20, 22])
    #expect(live.last?.body == .user(text: "Push it.\n\n[cwd: $/]"))
  }

  @Test func anUnknownReplayReasonReadsAsARequest() {
    #expect(
      MicaMessage(line: #"{"type":"history-begin","conversation":"c","reason":"rewind"}"#)
        == .historyBegin(conversation: "c", reason: .request))
    #expect(
      MicaMessage(line: #"{"type":"history-begin","conversation":"c","reason":"zzz"}"#)
        == .historyBegin(conversation: "c", reason: .request))
  }

  /// Only tool output is ever cut: the human's and the model's words arrive whole.
  @Test func wordsArriveUncutAndAnUnknownKindIsSkipped() {
    let long = String(repeating: "word ", count: 5000)
    let user = MicaMessage(
      line: #"{"type":"history","entry":{"kind":"user","seq":1,"at":"t","text":"\#(long)"}}"#)
    #expect(user?.historyEntry?.body == .user(text: long))
    let future = MicaMessage(
      line: #"{"type":"history","entry":{"kind":"hologram","seq":2,"at":"t","depth":3}}"#)
    #expect(future?.historyEntry?.body == .unknown(kind: "hologram"))
    let broken = MicaMessage(
      line: #"{"type":"history","entry":{"kind":"user","seq":3,"at":"t"}}"#)
    #expect(broken?.historyEntry?.body == .unknown(kind: "user"), "a known kind missing its text")
  }

  /// Version 1's `history` (role and text, never drawn) stays unknown.
  @Test func aVersionOneHistoryLineIsUnknown() {
    let old = MicaMessage(line: #"{"type":"history","role":"user","text":"hi"}"#)
    #expect(old == .unknown(type: "history"))
    #expect(MicaMessage(line: #"{"type":"history-done"}"#) == .unknown(type: "history-done"))
  }

  static func isHello(_ version: Int) -> (MicaMessage) -> Bool {
    { if case .hello(version, _, _, _) = $0 { true } else { false } }
  }

  static func expectHistoryThenDoneBeforeAnyPrompt(_ messages: [MicaMessage]) throws {
    let done = try #require(
      messages.firstIndex { if case .historyDone = $0 { true } else { false } })
    let lastHistory = messages.lastIndex { $0.historyEntry != nil } ?? 0
    let firstPrompt = messages.firstIndex { if case .prompt = $0 { true } else { false } }
    #expect(lastHistory < done)
    #expect(firstPrompt.map { done < $0 } ?? true)
  }
}

extension MicaMessage {
  fileprivate var historyEntry: MicaRecordEntry? {
    if case .history(let entry) = self { entry } else { nil }
  }
}

extension MicaRecordEntry.Body {
  fileprivate var isHarnessNotice: Bool {
    if case .notice(_, .harness) = self { true } else { false }
  }
}
