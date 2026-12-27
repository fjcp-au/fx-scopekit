import Foundation
import MacsSharedCore
import Testing

@testable import MacsShared

// The shared tool-row formatter's own suite. The Mac app carries the same tests
// against its ToolArgsFormat wrapper (Tests/fx-macroscope-tests/ToolArgsFormatTests.swift);
// the phone's TranscriptScreen renders through this type too, so the suite lives here,
// where both apps' dependency is tested directly.
@Suite struct ToolFormatTests {
  private let format = ToolFormat.self

  // MARK: Headline

  // MARK: The web tools

  @Test func aShortURLHeadlinesWithoutItsScheme() {
    #expect(format.headline(tool: "FETCH", args: "https://example.com/docs") == "example.com/docs")
    #expect(format.headline(tool: "fetch-url", args: "https://example.com") == "example.com")
    // Only https goes: a plain-http fetch says so.
    #expect(format.headline(tool: "FETCH", args: "http://example.com/a") == "http://example.com/a")
    // A replayed call's later lines are its other arguments.
    #expect(
      format.headline(tool: "FETCH URL", args: "https://example.com/x\nlimit: 500")
        == "example.com/x")
  }

  @Test func aLongURLKeepsItsHostAndCutsItsPath() {
    let url = "https://docs.example.com/" + String(repeating: "segment/", count: 12) + "page.html"
    let headline = format.headline(tool: "FETCH", args: url)
    #expect(headline.hasPrefix("docs.example.com/segment/"))
    #expect(headline.hasSuffix("…"))
    #expect(headline.count == format.fetchHeadlineLimit)
    // A host longer than the limit is still whole: only the path goes.
    let host = String(repeating: "a", count: 70) + ".example.com"
    #expect(format.headline(tool: "FETCH", args: "https://\(host)/a/b") == host + "/…")
    #expect(format.headline(tool: "FETCH", args: "https://\(host)") == host)
  }

  @Test func aSearchHeadlinesItsQuotedQuery() {
    #expect(format.headline(tool: "SEARCH", args: "swift testing") == "\"swift testing\"")
    #expect(
      format.headline(tool: "WEB SEARCH", args: "swift testing\nnum: 5") == "\"swift testing\"")
    #expect(format.headline(tool: "SEARCH", args: "") == "")
  }

  @Test func theWebToolsTwinsHeadlineAndLabelAlike() {
    // Live, a twin is the plain banner with `.stop`; replayed, its tool name says it.
    #expect(
      format.headline(tool: "FETCH URL UNSANDBOXED", args: "https://example.com/a")
        == "example.com/a")
    #expect(format.headline(tool: "web-search-unsandboxed", args: "q") == "\"q\"")
    #expect(format.displayName(tool: "FETCH", attention: .stop) == "FETCH URL UNSANDBOXED")
    #expect(
      format.displayName(tool: "FETCH URL UNSANDBOXED", attention: .stop) == "FETCH URL UNSANDBOXED"
    )
    #expect(format.displayName(tool: "SEARCH", attention: .stop) == "WEB SEARCH UNSANDBOXED")
    #expect(format.displayName(tool: "FETCH", attention: .plain) == "FETCH URL")
    #expect(format.displayName(tool: "WEB SEARCH", attention: .plain) == "WEB SEARCH")
    #expect(format.webTool("read-file") == nil)
  }

  @Test func theExpandLeavesOutOnlyWhatTheHeadlineShowsWhole() {
    #expect(format.headlineArgument(tool: "SEARCH", args: "swift testing") == "swift testing")
    // A fetch's headline may be cut: the expand keeps the whole URL.
    #expect(format.headlineArgument(tool: "FETCH", args: "https://example.com/a") == "")
    #expect(format.headlineArgument(tool: "READ FILE", args: "a.txt") == "a.txt")
  }

  @Test func aLongFetchsNarrationIsStillAnEcho() {
    let url = "https://example.com/" + String(repeating: "x", count: 80)
    #expect(
      format.expandedLog(
        tool: "FETCH", args: url,
        log: ["fetches \(url) (UNSANDBOXED)", "net: allowed example.com:443"])
        == ["net: allowed example.com:443"])
  }

  // MARK: Headline

  @Test func headlineFirstLineForOrdinaryTools() {
    #expect(format.headline(tool: "read-file", args: "Support/Info.plist") == "Support/Info.plist")
    #expect(format.headline(tool: "RUN SHELL", args: "echo hi\nsecond line") == "echo hi")
    #expect(format.headline(tool: "git-commit", args: "") == "")
  }

  @Test func headlineForRunSafeScriptIsScriptNameOnly() {
    #expect(
      format.headline(tool: "run-safe-script", args: "git-commit {\"message\": \"x\"}")
        == "git-commit")
    #expect(
      format.headline(tool: "RUN SAFE SCRIPT", args: "list-processes {'match': 'Terminal'}")
        == "list-processes")
    #expect(format.headline(tool: "run-safe-script", args: "swift-test") == "swift-test")
    #expect(format.headline(tool: "run-safe-script", args: "") == "")
  }

  @Test func headlineOmitsArgsOnlyForRunSafeScript() {
    #expect(format.headlineOmitsArgs(tool: "run-safe-script"))
    #expect(format.headlineOmitsArgs(tool: "RUN SAFE SCRIPT"))
    #expect(!format.headlineOmitsArgs(tool: "run-shell"))
    #expect(!format.headlineOmitsArgs(tool: "edit-file"))
  }

  @Test func expandBodyEmptyForSingleLinePlainArgs() {
    #expect(format.expandBody(tool: "read-file", args: "Support/Info.plist").isEmpty)
    #expect(format.expandBody(tool: "run-shell", args: "echo hi").isEmpty)
  }

  @Test func expandBodyNeverEchoesRunShellCommands() {
    // run-shell's commands live in shellLines (grey, $-prefixed) — the white
    // rest-of-args echo duplicated the headline (the user: "date, uptime in white and
    // then in grey runs: date uptime").
    #expect(format.expandBody(tool: "run-shell", args: "date\nuptime").isEmpty)
  }

  // MARK: Shell lines (run-shell's grey expansion)

  @Test func shellLinesPrefixEveryCommandLine() {
    #expect(format.shellLines(tool: "run-shell", args: "date\nuptime") == ["$ date", "$ uptime"])
  }

  @Test func singleLineCommandHasNoShellLines() {
    #expect(format.shellLines(tool: "run-shell", args: "echo hi").isEmpty)
  }

  @Test func shellLinesAreRunShellOnly() {
    #expect(format.shellLines(tool: "read-file", args: "a\nb").isEmpty)
  }

  // MARK: Script lines (run-safe-script's grey expansion)

  @Test func scriptLinesAreTheParametersAsYAML() {
    #expect(
      format.scriptLines(tool: "run-safe-script", args: "list-processes {'match': 'Terminal'}")
        == ["match: Terminal"])
    #expect(format.scriptLines(tool: "run-safe-script", args: "git-commit").isEmpty)
  }

  @Test func scriptLinesAreRunSafeScriptOnly() {
    #expect(format.scriptLines(tool: "read-file", args: "x {'a': 1}").isEmpty)
  }

  // MARK: The collapsed ellipsis

  @Test func ellipsisOnMultiLineCommandsOnly() {
    // The 0 sentinel reads as "the ellipsis fires": a count would read as random —
    // it only ever fired on multi-line commands (the user, 21 Oct).
    #expect(format.hiddenCount(tool: "run-shell", args: "date\nuptime", expanded: false) == 0)
    #expect(
      format.hiddenCount(tool: "run-shell", args: "date\nuptime\nsw_vers", expanded: false) == 0)
  }

  @Test func noEllipsisWhenExpandedOrSingleLine() {
    #expect(format.hiddenCount(tool: "run-shell", args: "date\nuptime", expanded: true) == nil)
    #expect(format.hiddenCount(tool: "run-shell", args: "echo hi", expanded: false) == nil)
    #expect(format.hiddenCount(tool: "read-file", args: "a\nb", expanded: false) == nil)
  }

  @Test func expandBodyParsesStructuredTrailingLinesAsYAML() {
    #expect(
      format.expandBody(
        tool: "edit-file",
        args:
          "Support/Info.plist\n{\"edits\": [{\"old\": \"a\", \"new\": \"b\"}, {\"old\": \"c\", \"new\": \"d\"}]}"
      )
        == ["edits:", "  - old: a", "    new: b", "  - old: c", "    new: d"])
  }

  @Test func expandBodyParsesWholeSingleLineArgsWhenStructured() {
    #expect(
      format.expandBody(tool: "edit-file", args: "{\"path\": \"x.swift\", \"edits\": []}")
        == ["path: x.swift", "edits: []"])
  }

  @Test func expandBodyForRunSafeScriptIsEmpty() {
    // run-safe-script's parameters expand grey (scriptLines) — the white echo
    // duplicated what the expand shows.
    #expect(
      format.expandBody(tool: "run-safe-script", args: "list-processes {'match': 'Terminal'}")
        .isEmpty)
    #expect(format.expandBody(tool: "run-safe-script", args: "git-commit").isEmpty)
  }

  @Test func expandBodyForRunSafeScriptKeepsUnstructuredParamsVerbatim() {
    // The old white-echo path was deleted; the verbatim rendering moved to scriptLines.
    #expect(
      format.scriptLines(tool: "run-safe-script", args: "git-commit --amend") == ["--amend"])
  }

  // MARK: JSON-ish parsing

  @Test func parsesJSON() {
    #expect(
      format.parseStructured("{\"a\": 1, \"b\": [true, null], \"c\": \"x\"}")
        == .object([
          ("a", .scalar("1")), ("b", .array([.scalar("true"), .scalar("null")])),
          ("c", .scalar("x")),
        ]))
  }

  @Test func parsesPythonRepr() {
    #expect(
      format.parseStructured("{'match': 'Terminal', 'n': 3, 'ok': True, 'x': None}")
        == .object([
          ("match", .scalar("Terminal")), ("n", .scalar("3")), ("ok", .scalar("True")),
          ("x", .scalar("None")),
        ]))
  }

  @Test func parsesNestedAndTrailingCommas() {
    #expect(
      format.parseStructured("{'a': [1, 2,], 'b': {'c': ['x',]}}")
        == .object([
          ("a", .array([.scalar("1"), .scalar("2")])),
          ("b", .object([("c", .array([.scalar("x")]))])),
        ]))
  }

  @Test func rejectsNonStructured() {
    #expect(format.parseStructured("Support/Info.plist") == nil)
    #expect(format.parseStructured("echo {hi") == nil)
    #expect(format.parseStructured("{unquoted: value}") == nil)
    #expect(format.parseStructured("{\"unterminated': 1}") == nil)
    #expect(format.parseStructured("") == nil)
  }

  @Test func bareScalars() {
    #expect(format.isBareScalar("42"))
    #expect(format.isBareScalar("-1.50"))
    #expect(format.isBareScalar("+2e3"))
    #expect(format.isBareScalar("None"))
    #expect(format.isBareScalar("true"))
    #expect(!format.isBareScalar("hello"))
    #expect(!format.isBareScalar(""))
  }

  // MARK: YAML rendering

  @Test func rendersScalarsAndNesting() {
    #expect(format.render(.scalar("x"), indent: "") == ["x"])
    #expect(
      format.render(
        .object([("a", .scalar("1")), ("b", .object([("c", .scalar("2"))]))]), indent: "")
        == ["a: 1", "b:", "  c: 2"])
    #expect(
      format.render(.array([.scalar("x"), .object([("k", .scalar("v"))])]), indent: "")
        == ["- x", "- k: v"])
  }

  @Test func rendersEmptyContainersInline() {
    #expect(format.render(.array([]), indent: "") == ["[]"])
    #expect(format.render(.object([]), indent: "") == ["{}"])
    #expect(format.render(.object([("list", .array([]))]), indent: "") == ["list: []"])
  }

  @Test func renderNestedArrayUnderKey() {
    #expect(
      format.render(
        .object([
          ("rows", .array([.object([("a", .scalar("1")), ("b", .scalar("2"))]), .scalar("tail")]))
        ]),
        indent: "")
        == ["rows:", "  - a: 1", "    b: 2", "  - tail"])
  }

  @Test func scalarsKeepSourceText() {
    #expect(
      format.render(format.parseStructured("{\"p\": 1.50}")!, indent: "") == ["p: 1.50"]
    )
  }

  // MARK: Expanded log

  @Test func expandedLogDropsNarrationEchoingHeadline() {
    #expect(
      format.expandedLog(tool: "run-shell", args: "echo hi", log: ["runs: echo hi", "exit 0"])
        == ["exit 0"])
    #expect(
      format.expandedLog(
        tool: "READ FILE", args: "Support/Info.plist", log: ["reads Support/Info.plist"]
      ).isEmpty)
    #expect(
      format.expandedLog(
        tool: "edit-file", args: "x.swift", log: ["edits x.swift", "2 edits applied"])
        == ["2 edits applied"])
  }

  @Test func expandedLogDropsRunSafeScriptLogWhole() {
    // run-safe-script's log is all narration — the JSON payload in it duplicates
    // the YAML the expand already shows grey (the user: "ditch the second chunk of
    // text, the JSON").
    #expect(
      format.expandedLog(
        tool: "run-safe-script", args: "git-commit {'message': 'x'}",
        log: ["runs safe script git-commit {'message': 'x'}"]
      ).isEmpty)
  }

  @Test func expandedLogDropsRunShellNarrationWhateverTheCommand() {
    // run-shell's narration joins a multi-line command with spaces ("runs: date
    // uptime"), so no exact match can catch it — the prefixes go whole.
    #expect(
      format.expandedLog(tool: "run-shell", args: "date\nuptime", log: ["runs: date uptime", "hi"])
        == ["hi"])
    #expect(format.expandedLog(tool: "run-shell", args: "date", log: ["ran: date"]).isEmpty)
  }

  @Test func expandedLogDropsTheUnsandboxedNarrationToo() {
    // The unsandboxed call narrates parenthesised — "runs (unsandboxed) ps …" — and
    // its expand reads like the normal run shell's: dollar-prefixed lines only
    // (the user). Output lines survive, as ever.
    #expect(
      format.expandedLog(
        tool: "RUN SHELL", args: "ps -ax", log: ["runs (unsandboxed) ps -ax", "PID TTY"])
        == ["PID TTY"])
    #expect(
      format.expandedLog(tool: "run-shell", args: "date", log: ["ran (unsandboxed) date"])
        .isEmpty)
  }

  @Test func expandedLogDropsCurrentMICAsNarrationForms() {
    // An older MICA's narration, as fx-microharness's tools.rs words it: the web tools,
    // read-binary's "(binary)", and the " (UNSANDBOXED)" an unsandboxed call appends.
    #expect(
      format.expandedLog(
        tool: "RUN SHELL", args: "ps -ax", log: ["runs (UNSANDBOXED): ps -ax", "PID TTY"])
        == ["PID TTY"])
    #expect(
      format.expandedLog(
        tool: "FETCH", args: "https://example.com", log: ["fetches https://example.com"]
      ).isEmpty)
    #expect(
      format.expandedLog(
        tool: "SEARCH", args: "swift testing", log: ["searches the web for 'swift testing'"]
      ).isEmpty)
    #expect(
      format.expandedLog(
        tool: "READ FILE", args: "a.txt", log: ["reads a.txt (UNSANDBOXED)", "denied"])
        == ["denied"])
    #expect(
      format.expandedLog(tool: "READ BINARY", args: "a.png", log: ["reads a.png (binary)"])
        .isEmpty)
  }

  @Test func expandedLogKeepsUnrelatedLines() {
    #expect(format.expandedLog(tool: "run-shell", args: "echo hi", log: ["hello"]) == ["hello"])
    #expect(format.expandedLog(tool: "run-shell", args: "echo hi", log: []).isEmpty)
  }

  @Test func expandedLogWithEmptyHeadlineKeepsEverything() {
    // The empty-headline case now only arises off run-shell (whose narration goes by
    // prefix, not by headline match).
    #expect(format.expandedLog(tool: "read-file", args: "", log: ["runs: "]) == ["runs: "])
  }

  // MARK: Empty expansions

  @Test func emptyExpandLinePromisesContentsForFileTools() {
    for tool in ["read-file", "READ FILE", "write-file", "read-binary"] {
      #expect(format.emptyExpandLine(tool: tool) == "to do: show contents")
    }
    // edit-file promises its edits, not its contents (the user — the placeholder
    // should name what the expansion would show).
    #expect(format.emptyExpandLine(tool: "edit-file") == "to do: show edits")
    // A twin promises what its sandboxed self does, not "(no output)".
    #expect(format.emptyExpandLine(tool: "EDIT FILE UNSANDBOXED") == "to do: show edits")
    #expect(format.emptyExpandLine(tool: "write-file-unsandboxed") == "to do: show contents")
  }

  @Test func emptyExpandLineAdmitsNoOutputForTheRest() {
    #expect(format.emptyExpandLine(tool: "run-shell") == "(no output)")
    #expect(format.emptyExpandLine(tool: "web-search") == "(no output)")
  }

  // MARK: Display names

  @Test func unsandboxedShellIsNamedUnsandboxed() {
    // MICA banners both shells "RUN SHELL"; the .stop attention is the difference,
    // and the yellow row should carry the tool's real name (the user). The suffix joins
    // the wire name as sent — rows display names verbatim, caps and spaces.
    #expect(format.displayName(tool: "RUN SHELL", attention: .stop) == "RUN SHELL UNSANDBOXED")
    #expect(format.displayName(tool: "run-shell", attention: .stop) == "run-shell UNSANDBOXED")
    #expect(format.displayName(tool: "RUN SHELL", attention: .plain) == "RUN SHELL")
    #expect(format.displayName(tool: "RUN SHELL", attention: .warn) == "RUN SHELL")
    // Every other tool passes through — a banner that already says "unsandboxed"
    // (should MICA ever send one) is not doubled.
    #expect(
      format.displayName(tool: "RUN SHELL UNSANDBOXED", attention: .stop)
        == "RUN SHELL UNSANDBOXED")
    #expect(format.displayName(tool: "read-file", attention: .stop) == "read-file")
  }

  // MARK: The attention enum itself

  @Test func attentionDecodesKnownWireStrings() {
    #expect(ToolAttention(rawValue: "plain") == .plain)
    #expect(ToolAttention(rawValue: "stop") == .stop)
    #expect(ToolAttention(rawValue: "warn") == .warn)
    #expect(ToolAttention(rawValue: "mystery") == nil)
  }
}
