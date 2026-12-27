import Foundation
import MacsSharedCore
import Testing

@testable import MacsShared
@testable import MicroProtocol

/// The simplified transcript's rows (UX wave 4, item 20261123215721): one set of choices for
/// macs and isos.
struct TranscriptRowModelTests {
  private let utc = TimeZone(identifier: "UTC")!

  private func date(_ text: String) -> Date {
    ISO8601DateFormatter().date(from: text)!
  }

  private func entry(
    _ id: Int, _ content: MicaTranscript.Content, at: String? = nil, sandboxed: Bool? = nil
  ) -> MicaTranscript.Entry {
    MicaTranscript.Entry(id: id, content: content, at: at.map(date), sandboxed: sandboxed)
  }

  private func tool(
    _ name: String, _ args: String, attention: ToolAttention = .plain, log: [String] = []
  ) -> MicaTranscript.Content {
    .tool(name: name, args: args, attention: attention, log: log)
  }

  private func rows(
    _ entries: [MicaTranscript.Entry], omitted: Int? = nil,
    compaction: [Int: CompactionSummary] = [:], network: [Int: CallNetwork] = [:],
    shell: [Int: ShellRun] = [:]
  ) -> [TranscriptRow] {
    TranscriptRows.rows(
      entries: entries, omittedNoteID: omitted, compaction: { compaction[$0] },
      network: { network[$0] }, shellRun: { shell[$0] }, timeZone: utc)
  }

  private func lines(_ rows: [TranscriptRow]) -> [TranscriptLine] {
    rows.compactMap { if case .line(let line) = $0.kind { line } else { nil } }
  }

  // MARK: The kept rows

  @Test func theHumansWordsAndTheRepliesStayAsTheyAre() {
    let out = rows([
      entry(1, .submission("fix it")), entry(2, .editorContext("A.swift · lines 1–2")),
      entry(3, .answer("Done.")),
    ])
    #expect(out.map(\.kind) == [.human("fix it", context: "A.swift · lines 1–2"), .answer("Done.")])
    #expect(out.map(\.id) == ["1", "3"])
  }

  @Test func shownTextIsItsOwnRowKeepingItsLabel() {
    let show = ShownText(format: .text, text: "a\nb", base: "$/")
    let out = rows([entry(1, .shown(label: "Output of make", show))])
    #expect(out.map(\.kind) == [.shown(label: "Output of make", show)])
    #expect(out.map(\.id) == ["1"])
  }

  // MARK: Tools

  @Test func aToolIsOneLineByItsNameWithAClickableMiddleCutPath() {
    let out = lines(rows([entry(1, tool("READ FILE", "Sources/a/B.swift"))]))
    #expect(
      out == [
        TranscriptLine(
          label: "read-file", detail: "Sources/a/B.swift", cut: .middle,
          action: .openFile(path: "Sources/a/B.swift"))
      ])
  }

  @Test func aToolWithNoPathHasNoClickAndATailCut() {
    let out = lines(rows([entry(1, tool("read-file", "README.md")), entry(2, tool("x", "two words/a"))]))
    #expect(
      out[0] == TranscriptLine(label: "read-file", detail: "README.md", action: .showCallDetails(entry: 1)))
    #expect(out[1].cut == .tail)
  }

  @Test func aCallThatOpensNothingElseOpensItsDetails() {
    let out = lines(rows([entry(7, tool("run-shell", "ls")), entry(8, tool("WRITE FILE", "a/b.swift"))]))
    #expect(out[1].action == .openFile(path: "a/b.swift"), "a file call still opens the file")
    let shell = lines(rows([entry(7, tool("x", "ls"))]))
    #expect(shell[0].action == .showCallDetails(entry: 7))
  }

  @Test func aShellCallGoesToItsShellAtItsCommand() {
    let run = ShellRun(shell: "2", id: "h7", command: "git status", origin: .agent, call: "c1")
    let out = lines(rows([entry(1, tool("RUN SHELL", "git status"))], shell: [1: run]))
    #expect(
      out == [
        TranscriptLine(
          label: "run-shell", detail: "git status", action: .goToShell(shell: "2", run: "h7"))
      ])
    // no run known: the call's details
    #expect(
      lines(rows([entry(1, tool("RUN SHELL", "git status"))]))[0].action == .showCallDetails(entry: 1))
  }

  @Test func aShellWaitAndAShellInterruptGoToTheirShellToo() {
    let wait = ShellRun(shell: "2", id: "h7", command: "sleep 9", origin: .agent, call: "c1")
    let stop = ShellRun(shell: "3", id: "h8", command: "sleep 9", origin: .agent, call: "c2")
    let out = lines(
      rows(
        [
          entry(1, tool("SHELL WAIT", "2")), entry(2, tool("shell-interrupt", "3")),
          entry(3, tool("edit-file", "a/b.swift")), entry(4, tool("git-switch", "feat/x")),
        ], shell: [1: wait, 2: stop]))
    #expect(out[0].label == "shell-wait" && out[0].action == .goToShell(shell: "2", run: "h7"))
    #expect(out[1].label == "shell-interrupt" && out[1].action == .goToShell(shell: "3", run: "h8"))
    // a tool that is no shell's carries no shell action
    #expect(out[2].action == .openFile(path: "a/b.swift"))
    #expect(out[3].action == .showCallDetails(entry: 4))
    // no run known: the call's details
    #expect(
      lines(rows([entry(1, tool("shell-wait", "2"))]))[0].action == .showCallDetails(entry: 1))
  }

  @Test func anUnsandboxedCallSaysSoInWordsAndTakesNoColour() {
    let out = lines(
      rows([
        entry(1, tool("RUN SHELL", "swift test", attention: .stop)),
        entry(2, tool("run-shell-unsandboxed", "ls", attention: .stop)),
        entry(3, tool("FETCH", "https://example.com/a", attention: .stop)),
        entry(4, tool("web-search", "swift sendable")),
      ]))
    #expect(out.map(\.label) == [
      "run-shell-unsandboxed", "run-shell-unsandboxed", "fetch-url-unsandboxed", "web-search",
    ])
    #expect(out.allSatisfy { !$0.isProblem })
    #expect(out[3].detail == "\"swift sendable\"")
    #expect(out[2].detail == "example.com/a" && out[2].action == .showCallDetails(entry: 3))
  }

  @Test func aFailedCallEndsInItsFailureAndOnlyThat() {
    let out = lines(
      rows([
        entry(1, tool("run-shell", "swift build", log: ["failed (exit 101)"])),
        entry(2, tool("edit-file", "a/b.swift", log: ["failed: no match"])),
        entry(3, tool("run-shell", "ok", log: ["some log line"])),
      ]))
    #expect(out[0].failure == "failed (exit 101)")
    #expect(out[1].failure == "failed: no match")
    #expect(out[2].failure == nil)
    #expect(!out[0].isProblem, "the failure is red, not the whole line")
  }

  @Test func onlyAFileToolsDetailIsAPathToOpen() {
    let out = lines(
      rows([
        entry(1, tool("git-switch", "feat/transcript-rows")),
        entry(2, tool("start-agent", "arch/comms")),
        entry(3, tool("run-slash-command", "/compact-agent")),
        entry(4, tool("EDIT FILE", "Sources/a.swift")),
        entry(5, tool("read-file-unsandboxed", "~/x/y.txt", attention: .stop)),
        entry(6, tool("web-search", "a/b")),
      ]))
    #expect(
      out[0] == TranscriptLine(
        label: "git-switch", detail: "feat/transcript-rows", action: .showCallDetails(entry: 1)))
    #expect(out[1].action == .showCallDetails(entry: 2) && out[1].cut == .tail)
    #expect(out[2].action == .showCallDetails(entry: 3) && out[2].cut == .tail)
    #expect(out[3].action == .openFile(path: "Sources/a.swift") && out[3].cut == .middle)
    #expect(out[4].action == .openFile(path: "~/x/y.txt"))
    #expect(out[5].action == .showCallDetails(entry: 6))
  }

  @MainActor
  @Test func aLiveFailedShellCallEndsInItsExitCodeFromTheEventToTheRow() {
    let t = MicaTranscript()
    t.started()
    t.apply(
      .message(
        .toolBanner(
          name: "RUN SHELL", args: "swift build", attention: .plain, tool: "run-shell", call: "c1")))
    t.apply(.message(.toolResult(tool: "run-shell", ok: false, summary: "exit code 2", call: "c1")))
    let out = lines(TranscriptRows.rows(of: t, timeZone: utc))
    #expect(out.count == 1)
    #expect(out[0].label == "run-shell" && out[0].detail == "swift build")
    #expect(out[0].failure == "failed (exit 2)")
  }

  @Test func theReplaysEndIsAttachedAndTheResumedNoteIsResumed() {
    let out = rows([
      entry(1, .answer("a")), entry(2, .historyEnd, at: "2026-11-26T07:52:00+00:00"),
      entry(3, .notice("[resumed: cut off]", .harness, .info)),
    ])
    #expect(out.map(\.kind) == [.answer("a"), .divider("attached 07:52"), .divider("resumed")])
  }

  @Test func twoDividersOfTheSameWordInARowAreOne() {
    let out = rows([
      entry(1, .notice("[resumed: cut off]", .harness, .info)),
      entry(2, .notice("[resumed: again]", .harness, .info)),
      entry(3, .answer("b")), entry(4, .notice("[resumed: later]", .harness, .info)),
      entry(5, .conversationDivider(id: "a", fresh: true)),
      entry(6, .conversationDivider(id: "b", fresh: true)),
    ])
    #expect(out.map(\.kind) == [
      .divider("resumed"), .answer("b"), .divider("resumed"),
      .divider("Conversation a (new)"), .divider("Conversation b (new)"),
    ])
  }

  // MARK: Network

  @Test func aCallsNetworkFollowsAsHostPlusEllipsisAndAnyRefusalAsBlocked() {
    var net = CallNetwork()
    net.add(NetReport(call: "c", verdict: .allowed, host: "developer.apple.com", port: 443))
    net.add(NetReport(call: "c", verdict: .allowed, host: "developer.apple.com", port: 443))
    net.add(NetReport(call: "c", verdict: .allowed, host: "cdn.example.com", port: 8443))
    net.add(NetReport(call: "c", verdict: .denied, host: "github.com", port: 443, rule: "allow"))
    net.add(NetReport(call: "c", verdict: .denied, host: "evil.test", port: 443, reason: "no"))
    let out = rows([entry(5, tool("fetch-url", "developer.apple.com/docs"))], network: [5: net])
    #expect(out.map(\.id) == ["5", "5.network", "5.blocked.0", "5.blocked.1"])
    let ls = lines(out)
    #expect(ls[1] == TranscriptLine(label: "Network", detail: "developer.apple.com/…, cdn.example.com:8443/…"))
    #expect(
      ls[2]
        == TranscriptLine(
          label: "Blocked", detail: "github.com:443", reason: "not in the network rules",
          isProblem: true))
    #expect(ls[3].reason == "no" && ls[3].isProblem)
    #expect(out[1].hover == nil, "only the call's own line has the time")
    // a proxy failure is red and not a refusal
    var broken = CallNetwork()
    broken.add(NetReport(call: "c", verdict: .fatal, reason: "boom"))
    let fatal = lines(rows([entry(1, tool("run-shell", "x"))], network: [1: broken]))
    #expect(fatal[1].label == "Network" && fatal[1].isProblem && fatal[1].detail == "proxy failed: boom")
  }

  @Test func aNetNoticeWithNoCallIsANetworkOrABlockedLine() {
    let out = lines(
      rows([
        entry(1, .notice("[net: allowed example.com:443]", .harness)),
        entry(2, .notice("[net: DENIED h:1 --- why]", .harness)),
      ]))
    #expect(out[0] == TranscriptLine(label: "Network", detail: "allowed example.com:443"))
    #expect(out[1].label == "Blocked" && out[1].isProblem)
  }

  // MARK: Notices, compaction, shell

  @Test func noticesAreNotesAndAProblemOneIsRed() {
    let out = lines(
      rows([
        entry(1, .notice("check your macromail", .harness, .info)),
        entry(2, .notice("warning: low disk", .harness, .warning)),
        entry(3, .harnessLine("check your macromail", origin: "mail")),
        entry(4, .stray("hi")), entry(5, .diagnostic("oops")), entry(6, .status("MICA ended.")),
        entry(7, .decision("Approved")),
      ]))
    #expect(out.map(\.label) == ["Note", "Note", "Note", "Note", "stderr", "Note", "Approval"])
    #expect(out.map(\.isProblem) == [false, true, false, false, false, false, false])
    #expect(out[6].detail == "Approved")
  }

  @Test func aCompactionIsALineWithItsFiguresAndAClickWhenItHasASummary() {
    let with = CompactionSummary(preTokens: 266_842, postTokens: 5_623, summary: "the gist")
    let without = CompactionSummary(preTokens: 100_000, postTokens: 5_000)
    let out = lines(
      rows(
        [entry(1, .notice(with.text, .harness)), entry(2, .notice(without.text, .harness))],
        compaction: [1: with, 2: without]))
    #expect(
      out[0]
        == TranscriptLine(
          label: "Compacted", detail: "266,842 → 5,623 tokens, summary",
          action: .showCompaction(with)))
    #expect(out[1] == TranscriptLine(label: "Compacted", detail: "100,000 → 5,000 tokens"))
    // a notice alone (no side table) still reads as a compaction
    let alone = lines(rows([entry(1, .notice("[compacted: 266842 → 5623 tokens]", .harness))]))
    #expect(alone[0].label == "Compacted")
  }

  @Test func aHumansShellLineIsAShellLineWithItsExitAndItsShell() {
    let run = ShellRun(shell: "1", id: "h1", command: "ls", origin: .human)
    let out = lines(
      rows(
        [
          entry(1, .shell(command: "ls", shared: false, output: "", code: 0)),
          entry(2, .shell(command: "false", shared: true, output: "", code: 1)),
          entry(3, .shell(command: "sleep 9", shared: false, output: "", code: nil)),
        ], shell: [1: run]))
    #expect(out[0] == TranscriptLine(label: "Shell", detail: "ls", action: .goToShell(shell: "1", run: "h1")))
    #expect(out[1].failure == "failed (exit 1)")
    #expect(out[2].failure == nil, "still running")
  }

  @Test func theEarlierNoteOffersToLoadThem() {
    let note = MicaReplay.omittedNote(3)
    let out = lines(rows([entry(9, .status(note))], omitted: 9))
    #expect(out[0].action == .showEarlier)
    #expect(lines(rows([entry(9, .status(note))]))[0].action == nil)
  }

  // MARK: What leaves the flow

  @Test func theProgressLineAndTheTurnsUsageLineAreNotRows() {
    var usage = TurnUsage()
    usage.input = 12_400
    usage.output = 214
    let out = rows([
      entry(1, .progress("Compacting… ", done: nil)), entry(2, .answer("ok"), at: "2026-11-26T07:54:10+00:00"),
      entry(3, .turnUsage(usage), at: "2026-11-26T07:54:11+00:00"),
    ])
    #expect(out.count == 1)
    #expect(out[0].hover == usage.summary, "the turn's usage is the last row's tooltip")
  }

  // MARK: Hover

  @Test func aRowsTooltipIsItsDateAndTime() {
    let out = rows([entry(1, tool("read-file", "a/b"), at: "2026-11-26T07:54:10+00:00"), entry(2, .answer("x"))])
    #expect(out[0].hover == "2026-11-26 07:54:10+00:00")
    #expect(out[1].hover == nil)
  }

  // MARK: Dividers

  @Test func theDividersThatStayAreTheRealEvents() {
    let out = rows([
      entry(1, .answer("a"), at: "2026-11-26T07:50:00+00:00"),
      entry(2, .historyEnd, at: "2026-11-26T07:52:00+00:00"),
      entry(3, .conversationDivider(id: "tabs", fresh: true)),
      entry(4, .notice("[restart: harness restarted]", .harness, .info), at: "2026-11-26T08:10:00+00:00"),
      entry(5, .notice("[resumed: cut off]", .harness, .info)),
    ])
    #expect(out.map(\.kind) == [
      .answer("a"), .divider("attached 07:52"), .divider("Conversation tabs (new)"),
      .divider("restarted 08:10"), .divider("resumed"),
    ])
  }

  @Test func aNewDayGetsADividerBeforeItsFirstRow() {
    let out = rows([
      entry(1, .answer("late"), at: "2026-11-25T23:50:00+00:00"),
      entry(2, .answer("same day"), at: "2026-11-25T23:59:00+00:00"),
      entry(3, .answer("next"), at: "2026-11-26T00:05:00+00:00"),
    ])
    #expect(out.map(\.kind) == [
      .answer("late"), .answer("same day"), .divider("Thu 26 Nov"), .answer("next"),
    ])
    #expect(out[2].entry == nil && out[2].id == "3.day")
  }

  @Test func everyRowHasItsOwnId() {
    var net = CallNetwork()
    net.add(NetReport(verdict: .allowed, host: "h", port: 443))
    let out = rows(
      [
        entry(1, tool("fetch-url", "h/x"), at: "2026-11-25T23:50:00+00:00"),
        entry(2, tool("fetch-url", "h/y"), at: "2026-11-26T23:50:00+00:00"),
      ], network: [1: net, 2: net])
    #expect(Set(out.map(\.id)).count == out.count)
  }

  // MARK: Unsandboxed calls

  private func call(
    _ name: String, unsandboxed: Bool?, log: [String] = [], attention: ToolAttention = .plain
  ) -> MicaTranscript.Content {
    var arguments: [String: MicaJSONValue] = [:]
    if let unsandboxed { arguments["unsandboxed"] = .bool(unsandboxed) }
    return .tool(
      name: name, args: "x", attention: attention, log: log, arguments: arguments)
  }

  private func marks(_ rows: [TranscriptRow]) -> [Bool] {
    lines(rows).map(\.unsandboxed)
  }

  @Test func aCallWithTheUnsandboxedArgumentGetsTheMarkWhateverItsTool() {
    let out = rows([
      entry(1, call("read-file", unsandboxed: true)),
      entry(2, call("RUN SHELL", unsandboxed: true)),
      entry(3, call("read-file", unsandboxed: false)),
      entry(4, call("read-file", unsandboxed: nil)),
    ])
    #expect(marks(out) == [true, true, false, false])
  }

  @Test func aSandboxedCallThatAsksIsNotMarked() {
    let out = rows([entry(1, call("set-pacing", unsandboxed: nil, attention: .stop))])
    #expect(marks(out) == [false])
  }

  @Test func aCallWithNoArgumentsIsMarkedByAnUnsandboxedTwinsName() {
    let out = rows([
      entry(1, .tool(name: "run-shell-unsandboxed", args: "x", attention: .stop, log: []))
    ])
    #expect(marks(out) == [true])
  }

  @Test func aDeclinedCallLosesTheMarkWhenItsDecisionArrives() {
    let waiting = rows([entry(1, call("run-shell", unsandboxed: true))])
    #expect(marks(waiting) == [true])
    for label in ["Denied", "Denied: not yet"] {
      let out = rows([entry(1, call("run-shell", unsandboxed: true)), entry(2, .decision(label))])
      #expect(marks(out) == [false, false])
    }
    let approved = rows([
      entry(1, call("run-shell", unsandboxed: true)), entry(2, .decision("Approved")),
    ])
    #expect(marks(approved) == [true, false])
  }

  @Test func eachDecisionAnswersTheOldestCallThatAsked() {
    let two = [
      entry(1, call("run-shell", unsandboxed: true)),
      entry(2, call("run-shell", unsandboxed: true)),
    ]
    let deniedFirst = rows(two + [entry(3, .decision("Denied")), entry(4, .decision("Approved"))])
    #expect(marks(deniedFirst) == [false, true, false, false])
    let deniedSecond = rows(two + [entry(3, .decision("Approved")), entry(4, .decision("Denied"))])
    #expect(marks(deniedSecond) == [true, false, false, false])
  }

  @Test func aSandboxedCallInBetweenTakesItsOwnDecision() {
    let out = rows([
      entry(1, call("run-shell", unsandboxed: true)),
      entry(2, call("set-pacing", unsandboxed: nil, attention: .stop)),
      entry(3, .decision("Approved")),
      entry(4, .decision("Denied")),
    ])
    #expect(marks(out) == [true, false, false, false])
    let first = rows([
      entry(1, call("run-shell", unsandboxed: true)),
      entry(2, call("read-file", unsandboxed: nil)),
      entry(3, .decision("Denied")),
    ])
    #expect(marks(first) == [false, false, false])
  }

  @Test func aDecisionFindsItsCallAcrossADayDivider() {
    let out = rows([
      entry(1, call("run-shell", unsandboxed: true), at: "2026-12-01T10:00:00Z"),
      entry(2, call("run-shell", unsandboxed: true), at: "2026-12-02T10:00:00Z"),
      entry(3, .decision("Approved"), at: "2026-12-02T10:00:05Z"),
      entry(4, .decision("Denied"), at: "2026-12-02T10:00:06Z"),
    ])
    #expect(marks(out) == [true, false, false, false])
  }

  @Test func aCallWhoseResultSaysTheUserDeclinedLosesTheMark() {
    let out = rows([
      entry(1, call("run-shell", unsandboxed: true, log: ["user declined to run this command: no"]))
    ])
    #expect(marks(out) == [false])
  }

  // MARK: The `sandboxed` flag (MICA's own word)

  @Test func theFlagMarksScriptsAndTheAlwaysHostToolsWhateverTheArguments() {
    let out = rows([
      entry(1, call("publish-release", unsandboxed: nil), sandboxed: false),
      entry(2, call("chrome-open", unsandboxed: nil), sandboxed: false),
      entry(3, call("render-web-page", unsandboxed: nil), sandboxed: false),
      entry(4, call("run-shell", unsandboxed: nil), sandboxed: false),
    ])
    #expect(marks(out) == [true, true, true, true])
  }

  @Test func aFlagOfTrueGivesNoMarkAndBeatsTheArguments() {
    let out = rows([
      entry(1, call("run-shell", unsandboxed: nil), sandboxed: true),
      entry(2, call("run-shell", unsandboxed: true), sandboxed: true),
    ])
    #expect(marks(out) == [false, false])
  }

  @Test func aRecordWithNoFlagFallsBackToTheArguments() {
    let out = rows([
      entry(1, call("run-shell", unsandboxed: true)),
      entry(2, call("run-shell", unsandboxed: nil)),
    ])
    #expect(marks(out) == [true, false])
  }

  @Test func aDeclinedFlaggedCallLosesTheMark() {
    let out = rows([
      entry(1, call("publish-release", unsandboxed: nil, attention: .stop), sandboxed: false),
      entry(2, .decision("Denied")),
    ])
    #expect(marks(out) == [false, false])
    let result = rows([
      entry(
        1,
        call("publish-release", unsandboxed: nil, log: ["user declined to run this command"]),
        sandboxed: false)
    ])
    #expect(marks(result) == [false])
  }

  @Test func aHostScriptThatNeverAsksTakesNoDecision() {
    let out = rows([
      entry(1, call("publish-release", unsandboxed: nil), sandboxed: false),
      entry(2, call("run-shell", unsandboxed: true), sandboxed: false),
      entry(3, .decision("Denied")),
    ])
    #expect(marks(out) == [true, false, false])
  }

  // MARK: A real transcript

  @MainActor
  @Test func aTranscriptsRowsComeFromItsEntriesAndItsSideTables() {
    let t = MicaTranscript()
    t.started()
    t.note("hello")
    let out = TranscriptRows.rows(of: t, timeZone: utc)
    #expect(lines(out) == [TranscriptLine(label: "Note", detail: "hello")])
    #expect(out[0].entry == t.entries[0].id)
  }
}
