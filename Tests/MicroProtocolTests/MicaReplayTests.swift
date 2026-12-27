import Foundation
import Testing

import MacsSharedCore
@testable import MicroProtocol

/// Protocol 2's replay drawn in the transcript's rows, against fx-microharness's fixtures
/// (`Fixtures/v2/`) and the mapping's edge cases.
@MainActor
struct MicaReplayTests {
  /// The rows a fixture stream draws, from a fresh process.
  private func rows(_ name: String) throws -> [MicaTranscript.Content] {
    let t = MicaTranscript()
    t.started()
    for message in try RecordReplayTests.stream(name) { t.apply(.message(message)) }
    return t.entries.map(\.content)
  }

  private static let unsandboxedShell = MicaTranscript.Content.tool(
    name: "RUN SHELL UNSANDBOXED",
    args: "cargo test -p mica-agent --test proxy\ntimeout: 300", attention: .stop, log: [],
    arguments: ["command": .string("cargo test -p mica-agent --test proxy"), "timeout": .number(300)])

  /// The fixture's compaction row: the entry's figures, its notice folded in.
  static let compactionRow = MicaTranscript.Content.notice(
    "Earlier conversation summarised · 41,250 → 6,120 tokens", .harness)

  @Test func theFullReplayDrawsEveryTurnThenTheLine() throws {
    let rows = try rows("replay-stream.jsonl")
    let start = try #require(rows.firstIndex(of: Self.compactionRow))
    let replay = Array(rows[start...])
    #expect(replay.last == .historyEnd, "the line between the replayed past and the live future")
    #expect(replay.count(where: { if case .submission = $0 { true } else { false } }) == 3)
    #expect(replay.count(where: { if case .tool = $0 { true } else { false } }) == 3)
    #expect(replay.count(where: { $0 == .decision("Approved") }) == 2)
    #expect(
      !replay.contains(.notice("[compacted: 41250 -> ~6120 tokens]", .plain)),
      "the notice is folded into the compaction's row")
    #expect(replay.count(where: { $0 == Self.compactionRow }) == 1, "one marker")
    #expect(replay.contains(.answer("All 200 pass, the new handshake test included.")))
    #expect(replay.contains(Self.unsandboxedShell))
    #expect(!replay.contains(.answer("")), "a reply that was only tool calls draws no answer")
    #expect(rows.firstIndex(of: .historyEnd) == rows.count - 1, "one line, at the end")
  }

  @Test func aCapBelowTheReplayLetsGoOfTheKeptStateOfTheRowsItDrops() throws {
    let t = MicaTranscript()
    t.started()
    t.maxEntries = 3
    for message in try RecordReplayTests.stream("replay-stream.jsonl") { t.apply(.message(message)) }
    #expect(t.compactions.isEmpty, "the compaction opened the replay and went with its row")
    #expect(!t.entries.contains { $0.content == Self.compactionRow })
    #expect(t.entries.last?.content == .historyEnd)
    #expect(t.earlierOmitted > 0, "what the cap dropped can be asked for again")
  }

  @Test func theCompactionSummaryOpensTheReplay() throws {
    let t = MicaTranscript()
    t.started()
    for message in try RecordReplayTests.stream("replay-stream.jsonl") { t.apply(.message(message)) }
    let row = try #require(t.entries.first { $0.content == Self.compactionRow })
    let compaction = try #require(t.compaction(forEntry: row.id))
    #expect(compaction.summary?.hasPrefix("The human asked which tests cover the proxy.") == true)
    #expect(compaction.canExpand)
    #expect(compaction.noticeFolded)
    #expect(t.compactions.count == 1)
    #expect(
      !t.entries.contains { if case .answer(let text) = $0.content { text == compaction.summary } else { false } },
      "the summary is behind the row, not drawn as an answer")
  }

  @Test func aCappedReplaySaysWhatItLeftOutAboveTheTail() throws {
    let rows = try rows("replay-stream-capped.jsonl")
    let note = try #require(rows.firstIndex(of: .status(MicaReplay.omittedNote(14))))
    // Seq 15 is a reply that was only a tool call, so the tail's first row is the call.
    #expect(
      rows[note + 1]
        == .tool(
          name: "RUN SHELL UNSANDBOXED",
          args: "cargo test -p mica-agent --test proxy -- --test-threads 1\ntimeout: 600",
          attention: .stop, log: [],
          arguments: [
            "command": .string("cargo test -p mica-agent --test proxy -- --test-threads 1"),
            "timeout": .number(600),
          ]))
    #expect(rows.last == .historyEnd)
    #expect(rows[note...].count(where: { $0 == .historyEnd }) == 1)
    #expect(MicaReplay.omittedNote(1) == "1 earlier entry not shown")
  }

  /// fx-microprotocol 1.70.0: a switch replays the new conversation, which replaces the
  /// old one on screen, under its divider. The fixture switches to `tabs` (two entries),
  /// then to a fresh one, which leaves only its divider.
  @Test func aSwitchClearsAndShowsTheNewConversationUnderItsDivider() throws {
    let messages = try RecordReplayTests.stream("divider.jsonl")
    let t = MicaTranscript()
    t.started()
    var afterFirst: [MicaTranscript.Content] = []
    for message in messages {
      t.apply(.message(message))
      if case .title = message, afterFirst.isEmpty { afterFirst = t.entries.map(\.content) }
    }
    #expect(
      afterFirst == [
        .conversationDivider(id: "tabs", fresh: false),
        .submission("Should tabs keep their own scrollback?"),
        .answer("Yes: each tab is its own session, so its scrollback is its own."),
        .historyEnd,
      ])
    #expect(t.entries.map(\.content) == [.conversationDivider(id: "093512", fresh: true)])
  }

  /// An older MICA's switch (no `history-begin`) still draws the divider alone.
  @Test func anUnbracketedSwitchDrawsTheDividerOnly() {
    let t = MicaTranscript()
    t.started()
    t.apply(.message(.conversationDivider(id: "tabs", fresh: false)))
    t.apply(.message(.title(activity: .idle)))
    #expect(t.entries.map(\.content) == [.conversationDivider(id: "tabs", fresh: false)])
  }

  @Test func aToolCallLeadsWithItsHeadlineArgument() {
    #expect(
      MicaReplay.bannerArgs(["path": .string("a.rs"), "old": .string("x"), "count": .number(2)])
        == "a.rs\ncount: 2\nold: x")
    #expect(MicaReplay.bannerArgs(["command": .string("ls"), "path": .string("p")]) == "ls\npath: p")
    #expect(MicaReplay.bannerArgs(["flag": .bool(true), "n": .null]) == "flag: true\nn: null")
    #expect(MicaReplay.bannerArgs([:]) == "")
    #expect(MicaReplay.bannerName("read-file") == "READ FILE")
  }

  @Test func aResultIsNotedOnItsToolRow() {
    var rows: [MicaTranscript.Content] = []
    let long = String(repeating: "x", count: 130)
    for body: MicaRecordEntry.Body in [
      .toolCall(callID: "c", tool: "run-shell", arguments: ["command": .string("make")]),
      .toolResult(callID: "c", tool: "run-shell", ok: false, content: "\nexit code 2\nmore", attachments: []),
      .toolCall(callID: "s", tool: "run-shell", arguments: ["command": .string("ls")]),
      .toolResult(callID: "s", tool: "run-shell", ok: true, content: "exit code: 0\na", attachments: []),
      .toolCall(callID: "d", tool: "read-file", arguments: ["path": .string("p")]),
      .toolResult(callID: "d", tool: "read-file", ok: true, content: "p --- 3 lines\n1 a", attachments: []),
      .toolCall(callID: "w", tool: "fetch-url", arguments: ["url": .string("u")]),
      .toolResult(callID: "w", tool: "fetch-url", ok: true, content: long, attachments: []),
    ] {
      MicaReplay.draw(MicaRecordEntry(seq: 1, at: "", body: body), into: &rows)
    }
    #expect(
      rows == [
        .tool(
          name: "RUN SHELL", args: "make", attention: .plain, log: ["failed (exit 2)"],
          arguments: ["command": .string("make")]),
        .tool(
          name: "RUN SHELL", args: "ls", attention: .plain, log: [],
          arguments: ["command": .string("ls")]),
        .tool(
          name: "READ FILE", args: "p", attention: .plain, log: ["→ p --- 3 lines"],
          arguments: ["path": .string("p")]),
        .tool(
          name: "FETCH URL", args: "u", attention: .plain,
          log: ["→ " + String(repeating: "x", count: MicaReplay.summaryLength)],
          arguments: ["url": .string("u")]),
      ])
  }

  @Test func aRefusedFetchKeepsItsWholeFirstLineRuleIncluded() {
    // fx-microtoolbox's 403 reply puts the proxy's denial, rule and all, on its first
    // line: the replay's note keeps all of it, where the live summary stops at 120.
    let refusal =
      "error: HTTP 403 from 'https://api.example.com/v1/items?page=2': denied by the sandbox "
      + "network rules: no allow matches 'api.example.com' port 443 --- add { action = \"allow\", "
      + "op = \"network\", host = \"api.example.com\", port = 443 } to a config.toml ([toolbox] rules)"
    var rows: [MicaTranscript.Content] = []
    let url = "https://api.example.com/v1/items?page=2"
    for body: MicaRecordEntry.Body in [
      .toolCall(callID: "f", tool: "fetch-url", arguments: ["url": .string(url)]),
      .toolResult(callID: "f", tool: "fetch-url", ok: false, content: refusal, attachments: []),
    ] {
      MicaReplay.draw(MicaRecordEntry(seq: 1, at: "", body: body), into: &rows)
    }
    #expect(
      rows == [
        .tool(
          name: "FETCH URL", args: url, attention: .plain, log: ["failed: " + refusal],
          arguments: ["url": .string(url)])
      ])
  }

  @Test func entriesWithNothingToShowDrawNothing() {
    var rows: [MicaTranscript.Content] = []
    for body: MicaRecordEntry.Body in [
      .session(mica: "1.57.0", core: "micro", provider: "p"), .retract(of: 2, reason: "r"),
      .unknown(kind: "future"), .assistant(text: "  \n", calls: 1),
      .toolResult(callID: "x", tool: "t", ok: false, content: "orphan", attachments: []),
    ] {
      MicaReplay.draw(MicaRecordEntry(seq: 1, at: "", body: body), into: &rows)
    }
    #expect(rows.isEmpty)
  }

  @Test func approvalsReadAsTheLiveDecisionDid() {
    #expect(MicaTranscript.decisionLabel(answer: "y", approved: true) == "Approved")
    #expect(MicaTranscript.decisionLabel(answer: "5", approved: true) == "Approved for 5 minutes")
    #expect(MicaTranscript.decisionLabel(answer: "y: fine", approved: true) == "Approved: fine")
    #expect(
      MicaTranscript.decisionLabel(answer: "n: use the sandboxed fetch", approved: false)
        == "Denied: use the sandboxed fetch")
    #expect(MicaTranscript.decisionLabel(answer: "n", approved: false) == "Denied")
  }

  /// The harness ends each human message in the record with its turn line (fx-agents-arch
  /// "Decided in the build"): the replay shows what the human typed.
  @Test func aReplayedMessageDropsItsTurnLine() {
    var rows: [MicaTranscript.Content] = []
    MicaReplay.draw(
      MicaRecordEntry(seq: 1, at: "", body: .user(text: "run the tests\n\n[cwd: $/docs/]")), into: &rows)
    #expect(rows == [.submission("run the tests")])
  }

  /// An entry with a `context` (fx-microprotocol 4.3.0): the text is the human's, drawn as
  /// typed even when it ends in a line that looks like the turn line; the chip is from the
  /// context. An entry without one is parsed, as above.
  @Test func aReplayedMessageWithAContextShowsItsTextAsTyped() {
    var rows: [MicaTranscript.Content] = []
    let typed = "run the tests\n\n[cwd: $/docs/]"
    MicaReplay.draw(
      MicaRecordEntry(
        seq: 1, at: "", body: .user(text: typed),
        context: "[editor: $/src/a.rs, cursor at 7:1]\n[now: 2026-11-19 09:00:00+11:00 (Thu)]\n[cwd: $/]"),
      into: &rows)
    #expect(rows == [.submission(typed), .editorContext("a.rs · line 7")])
    var plain: [MicaTranscript.Content] = []
    MicaReplay.draw(
      MicaRecordEntry(
        seq: 2, at: "", body: .user(text: "go"), context: "[now: 2026-11-19 09:00:00+11:00 (Thu)]\n[cwd: $/]"),
      into: &plain)
    #expect(plain == [.submission("go")])
    var queued: [MicaTranscript.Content] = []
    MicaReplay.draw(
      MicaRecordEntry(
        seq: 3, at: "", body: .user(text: "check your macromail"), origin: "mail",
        context: "[cwd: $/]"),
      into: &queued)
    #expect(queued == [.harnessLine("check your macromail", origin: "mail")])
  }

  @Test func aShellRunAndANoticeReplayAsTheyRan() {
    var rows: [MicaTranscript.Content] = []
    MicaReplay.draw(
      MicaRecordEntry(seq: 1, at: "", body: .shell(command: "ls", output: "a\n", code: 1, shared: true)),
      into: &rows)
    MicaReplay.draw(MicaRecordEntry(seq: 2, at: "", body: .notice(text: "hi", voice: .plain)), into: &rows)
    #expect(rows == [.shell(command: "ls", shared: true, output: "a\n", code: 1), .notice("hi", .plain)])
  }

  /// The claude core's summary leads with its tools list in a `<system-reminder>` block;
  /// left in, the summary drew as raw source (12 Nov).
  @Test func aSummaryIsDrawnWithoutItsLeadingReminderBlocks() {
    let summary =
      "<system-reminder>\n&lt;tools-used-before-summary>mcp__mica__read-file&lt;/tools-used-before-summary>\n</system-reminder>\nSummary:\n1. **Primary request**"
    var rows: [MicaTranscript.Content] = []
    var extras = MicaReplay.Extras()
    MicaReplay.draw(
      MicaRecordEntry(
        seq: 1, at: "",
        body: .compaction(summary: summary, core: "claude", kept: 0, preTokens: nil, postTokens: nil)),
      into: &rows, extras: &extras)
    #expect(rows == [.notice(CompactionSummary.title, .harness)], "no figures: the title alone")
    #expect(extras.compactions[0]?.summary == "Summary:\n1. **Primary request**")
    #expect(
      MicaReplay.summaryText("<system-reminder>a</system-reminder>\n <system-reminder>b</system-reminder>\nText")
        == "Text")
  }

  /// Only leading, closed blocks go, and never the whole summary.
  @Test func aSummaryKeepsWhatIsNotALeadingReminderBlock() {
    for summary in [
      "Plain summary", "Text <system-reminder>x</system-reminder>", "<system-reminder>never closed",
      "<system-reminder>only this</system-reminder>\n",
    ] {
      #expect(MicaReplay.summaryText(summary) == summary)
    }
  }

  private func replayNotices(_ texts: [String]) -> [MicaTranscript.Content] {
    var rows: [MicaTranscript.Content] = []
    for (i, text) in texts.enumerated() {
      MicaReplay.draw(
        MicaRecordEntry(seq: i + 1, at: "", body: .notice(text: text, voice: .harness)), into: &rows)
    }
    return rows
  }

  /// An older record holds every repeat; the replay draws the run as MICA now draws it
  /// live: one line and a count.
  @Test func aRunOfTheSameNetReportIsOneLineWithACount() {
    let denied = "[net: DENIED github.com:443 --- add { action = \"allow\" }]"
    #expect(
      replayNotices([denied, denied, denied])
        == [.notice("[net: DENIED github.com:443 --- add { action = \"allow\" } × 3]", .harness)])
  }

  /// A newer record holds the first line and MICA's count line, which counts the run.
  @Test func aRecordedCountLineIsFoldedIntoItsFirstLine() {
    #expect(
      replayNotices(["[net: allowed a.com:443]", "[net: allowed a.com:443 × 4]"])
        == [.notice("[net: allowed a.com:443 × 4]", .harness)])
  }

  @Test func differentReportsAndOtherNoticesStayApart() {
    let texts = [
      "[net: allowed a.com:443]", "[net: allowed b.com:443]", "[rate limit: x]", "[rate limit: x]",
      "[net: allowed b.com:443]",
    ]
    #expect(replayNotices(texts) == texts.map { .notice($0, .harness) })
  }

  private func compaction(_ seq: Int, pre: Int?, post: Int?) -> MicaRecordEntry {
    MicaRecordEntry(
      seq: seq, at: "",
      body: .compaction(summary: "S\(seq)", core: "claude", kept: 0, preTokens: pre, postTokens: post))
  }

  private func notice(_ seq: Int, _ text: String) -> MicaRecordEntry {
    MicaRecordEntry(seq: seq, at: "", body: .notice(text: text, voice: .harness))
  }

  /// The claude core's: the entry, a kept copy, then its notice, which folds in.
  @Test func aReplayedCompactionIsOneRowWithItsFigures() {
    var rows: [MicaTranscript.Content] = []
    var extras = MicaReplay.Extras()
    for entry in [
      compaction(1, pre: 266_842, post: 5623),
      MicaRecordEntry(seq: 2, at: "", body: .user(text: "kept")),
      notice(3, "[compacted: 266842 → 5623 tokens]"),
    ] {
      MicaReplay.draw(entry, into: &rows, extras: &extras)
    }
    #expect(
      rows == [
        .notice("Earlier conversation summarised · 266,842 → 5,623 tokens", .harness),
        .submission("kept"),
      ])
    #expect(extras.compactions.keys.sorted() == [0])
    #expect(extras.compactions[0]?.noticeFolded == true)
  }

  /// An entry without figures takes the notice's.
  @Test func theNoticeFillsFiguresTheEntryLacks() {
    var rows: [MicaTranscript.Content] = []
    var extras = MicaReplay.Extras()
    for entry in [compaction(1, pre: nil, post: nil), notice(2, "[compacted: ~41250 -> ~6120 tokens]")] {
      MicaReplay.draw(entry, into: &rows, extras: &extras)
    }
    #expect(rows == [.notice("Earlier conversation summarised · ~41,250 → ~6,120 tokens", .harness)])
    #expect(extras.compactions[0]?.summary == "S1")
  }

  /// A notice with no compaction before it (the entry was past the cap) is a row of its
  /// own, with no summary; and a second compaction's notice folds into the second row,
  /// not the first.
  @Test func aNoticeWithoutItsEntryIsARowOfItsOwn() {
    var rows: [MicaTranscript.Content] = []
    var extras = MicaReplay.Extras()
    for entry in [
      notice(1, "[compacted: 10 → 1 tokens]"),
      compaction(2, pre: 100, post: 10),
      notice(3, "[compacted: 100 → 10 tokens]"),
      compaction(4, pre: nil, post: nil),
      notice(5, "[compacted: 200 → 20 tokens]"),
    ] {
      MicaReplay.draw(entry, into: &rows, extras: &extras)
    }
    #expect(
      rows == [
        .notice("Earlier conversation summarised · 10 → 1 tokens", .harness),
        .notice("Earlier conversation summarised · 100 → 10 tokens", .harness),
        .notice("Earlier conversation summarised · 200 → 20 tokens", .harness),
      ])
    #expect(extras.compactions[0]?.summary == nil)
    #expect(extras.compactions[1]?.summary == "S2")
    #expect(extras.compactions[2]?.summary == "S4")
  }

  /// Live, MICA sends only the notice: it becomes the row, with nothing to expand.
  @Test func aLiveCompactionNoticeIsTheRow() throws {
    let t = MicaTranscript()
    t.started()
    t.apply(.message(.progress(text: "Compacting... ")))
    t.apply(.message(.progressDone(text: "done.", blankAfter: false)))
    t.apply(
      .message(
        .notice(
          text: "[compacted: 266842 → 5623 tokens]", voice: .harness, blankAfter: false,
          separate: false, severity: nil)))
    t.apply(
      .message(
        .notice(
          text: "[compacted: 10 → 1 tokens]", voice: .plain, blankAfter: false, separate: false,
          severity: nil)))
    let rows = t.entries.map(\.content)
    #expect(
      rows == [
        .progress("Compacting... ", done: "done."),
        .notice("Earlier conversation summarised · 266,842 → 5,623 tokens", .harness),
        .notice("Earlier conversation summarised · 10 → 1 tokens", .harness),
      ])
    let first = try #require(t.compaction(forEntry: t.entries[1].id))
    #expect(first.summary == nil)
    #expect(!first.canExpand)
    #expect(t.compaction(forEntry: t.entries[2].id)?.preTokens == 10)
    #expect(t.compaction(forEntry: t.entries[0].id) == nil)
    t.clear()
    #expect(t.compactions.isEmpty)
  }

  @Test func theDividerHasWords() {
    let t = MicaTranscript()
    #expect(t.text(.conversationDivider(id: "tabs", fresh: false)) == "Conversation tabs")
    #expect(MicaTranscript.dividerLabel(id: "093512", fresh: true) == "Conversation 093512 (new)")
  }
}

/// A recorded call's caution comes from its `unsandboxed` argument, with the old suffix kept
/// for older records.
struct RanUnsandboxedTests {
  @Test func theArgumentOrTheOldSuffixMarksAnUnsandboxedCall() {
    #expect(MicaReplay.ranUnsandboxed(tool: "run-shell", arguments: ["unsandboxed": .bool(true)]))
    #expect(!MicaReplay.ranUnsandboxed(tool: "run-shell", arguments: ["unsandboxed": .bool(false)]))
    #expect(!MicaReplay.ranUnsandboxed(tool: "run-shell", arguments: [:]))
    #expect(MicaReplay.ranUnsandboxed(tool: "run-shell-unsandboxed", arguments: [:]))
  }
}
