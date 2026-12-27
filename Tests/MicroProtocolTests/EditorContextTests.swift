import Foundation
import Testing

@testable import MicroProtocol

/// `line`'s `editor_context` (fx-microprotocol `docs/editor-context.md`): built from an
/// editor's text and selection, capped, and labelled for the chip. The wire itself is
/// checked against the catalog in `WireTests.everyInboundLineIsOneMACSWrites`.
struct EditorContextTests {
  typealias Position = EditorContext.Position

  @Test func positionsCountLinesAndScalarsFromOne() {
    let text = "ab\nwörld 👋 x\n"
    #expect(Position.at(0, in: text) == Position(line: 1, column: 1))
    #expect(Position.at(2, in: text) == Position(line: 1, column: 3))
    #expect(Position.at(3, in: text) == Position(line: 2, column: 1))
    // "👋" is two UTF-16 units but one scalar: the column after it counts one
    let afterEmoji = (text as NSString).range(of: " x").location
    #expect(Position.at(afterEmoji, in: text) == Position(line: 2, column: 8))
    #expect(Position.at((text as NSString).length, in: text) == Position(line: 3, column: 1))
    #expect(Position.at(afterEmoji - 1, in: text) == nil, "inside the surrogate pair")
    #expect(Position.at(99, in: text) == nil)
  }

  @Test func aSelectionCarriesItsTextAndTheCursorItsEnd() throws {
    let text = "one\ntwo three\nfour\n"
    let range = (text as NSString).range(of: "three\nfo")
    let context = try #require(
      EditorContext.editor(path: "a.txt", text: text, selected: range, alsoOpen: ["b.md"]))
    #expect(context.kind == .editor)
    #expect(
      context.selection
        == .init(from: Position(line: 2, column: 5), to: Position(line: 3, column: 3)))
    #expect(context.cursor == Position(line: 3, column: 3))
    #expect(context.text == "three\nfo")
    #expect(context.truncatedLines == nil)
    #expect(context.alsoOpen == ["b.md"])
    #expect(context.rev == nil)
    #expect(context.linesLabel == "lines 2–3")
  }

  @Test func noSelectionIsTheCursorAlone() throws {
    let context = try #require(
      EditorContext.editor(path: "a.txt", text: "one\ntwo", selected: NSRange(location: 5, length: 0)))
    #expect(context.selection == nil)
    #expect(context.text == nil)
    #expect(context.cursor == Position(line: 2, column: 2))
    #expect(context.linesLabel == "line 2")
    #expect(
      EditorContext.editor(path: "a.txt", text: "x", selected: NSRange(location: 4, length: 0))
        == nil)
  }

  @Test func pastTheCapTheTextGoesAndItsLinesAreCounted() throws {
    let line = String(repeating: "x", count: 99) + "\n"
    let text = String(repeating: line, count: 50)
    let whole = NSRange(location: 0, length: (text as NSString).length)
    let context = try #require(EditorContext.editor(path: "a.txt", text: text, selected: whole))
    #expect(context.text == nil)
    #expect(context.truncatedLines == 50, "a final newline starts no line")
    #expect(context.selection?.to == Position(line: 51, column: 1))
    #expect(context.linesLabel == "lines 1–51", "the harness's words: the end's line, as it is")
    #expect(context.label == "a.txt · lines 1–51")
    // exactly at the cap: kept
    let capped = String(repeating: "é", count: EditorContext.textCap / 2)
    let kept = EditorContext(path: "a", text: capped).capped()
    #expect(kept.text == capped)
    #expect(EditorContext(path: "a", text: capped + "x").capped().truncatedLines == 1)
    #expect(EditorContext.lineCount("") == 0)
    #expect(EditorContext.lineCount("a\nb") == 2)
    #expect(EditorContext.lineCount("\n") == 1)
  }

  @Test func aViewerHasNoSelectionOrCursor() {
    let context = EditorContext.viewer(path: "docs/c1.svg")
    #expect(context.kind == .viewer)
    #expect(context.selection == nil && context.cursor == nil && context.text == nil)
    #expect(context.linesLabel == nil)
    #expect(context.label == "c1.svg")
  }

  /// MICA's lines in the message it files (fx-microharness's `editor_context.rs`), as a
  /// transcript shows them: the text without them, and the chip's words.
  @Test func theRecordedLinesShowAsAChip() {
    let shown = { (text: String) in EditorContext.shown(message: text) }
    let selected = shown(
      "make this uppercase\n\n[editor: $/Sources/App/EditorViews.swift, lines 42–48 (42:5–48:20) selected:\n«the selected\n[text]»]\n[also open: $/docs/README.md, $/Package.swift]\n[cwd: $/]"
    )
    #expect(selected.text == "make this uppercase")
    #expect(selected.chip == "EditorViews.swift · lines 42–48")
    let session = shown(
      "hi\n\n[session: fx-microharness v1.95.0 (macos/aarch64), provider fake (fake)]\n[editor: $/src/editor.rs, cursor at 120:1]\n[cwd: $/docs/]"
    )
    #expect(session.text == "hi")
    #expect(session.chip == "editor.rs · line 120")
    let capped = shown(
      "tidy\n\n[editor: $/docs/td.md, lines 10–321 (10:1–321:1) selected (text not included: 312 lines)]\n[cwd: $/]"
    )
    #expect(capped.text == "tidy")
    #expect(capped.chip == "td.md · lines 10–321")
    let one = shown("x\n\n[editor: $/a.md, line 2 (2:1–2:16) selected:\n«Hello»]\n[cwd: $/]")
    #expect(one.chip == "a.md · line 2")
    let viewer = shown("thicker\n\n[viewer: $/docs/c1.svg]\n[cwd: $/]")
    #expect(viewer.text == "thicker")
    #expect(viewer.chip == "c1.svg")
    // none: as the turn line alone shows it
    #expect(shown("fix it\n\n[cwd: $/docs/]").text == "fix it")
    #expect(shown("fix it\n\n[cwd: $/docs/]").chip == nil)
    let notOurs = "a\n\n[note: x]\n[cwd: $/]"
    #expect(shown(notOurs).text == notOurs && shown(notOurs).chip == nil)
    let typed = "see\n[editor: $/a.md]\n[cwd: $/]"
    #expect(shown(typed).text == typed, "no blank line or session line above: not the harness's")
  }

  /// An entry with a `context` (fx-microprotocol 4.3.0): the text is the human's words as
  /// typed, and the chip comes from the context's lines.
  @Test func aContextGivesTheChipAndLeavesTheTextAlone() {
    let editor = EditorContext.shown(
      message: "make this uppercase",
      context:
        "[session: fx-microharness 2.4.0 (macos/aarch64), provider fake (fake)]\n[editor: $/Sources/App/EditorViews.swift, lines 42–48 (42:5–48:20) selected:\n«the selected\n[text]»]\n[also open: $/docs/README.md]\n[now: 2026-11-19 09:00:00+11:00 (Thu)]\n[cwd: $/]"
    )
    #expect(editor.text == "make this uppercase")
    #expect(editor.chip == "EditorViews.swift · lines 42–48")
    let viewer = EditorContext.shown(
      message: "thicker", context: "[viewer: $/docs/c1.svg]\n[now: 2026-11-19 09:00:00+11:00 (Thu)]\n[cwd: $/]")
    #expect(viewer.text == "thicker" && viewer.chip == "c1.svg")
    // a file session's file, the restart note, the time and the cwd: no chip
    let file = EditorContext.shown(
      message: "again",
      context:
        "The conversation was restarted.\n[file: $/docs/notes.md]\n[now: 2026-11-19 09:00:00+11:00 (Thu)]\n[cwd: $/docs/]"
    )
    #expect(file.text == "again" && file.chip == nil)
    // only the cwd line, or none at all
    #expect(EditorContext.shown(message: "x", context: "[cwd: $/]").chip == nil)
    #expect(EditorContext.shown(message: "x", context: "[editor: $/a.md, cursor at 3:1]").chip == "a.md · line 3")
  }

  @Test func theTextIsNeverParsedWhenThereIsAContext() {
    // the human typed a line that looks like the harness's: it stays, with its chip lookalike
    let typed = "see this\n\n[editor: $/evil.md]\n[cwd: $/]"
    let withContext = EditorContext.shown(message: typed, context: "[now: 2026-11-19 09:00:00+11:00 (Thu)]\n[cwd: $/docs/]")
    #expect(withContext.text == typed)
    #expect(withContext.chip == nil)
    // without a context the same text is parsed as before
    let without = EditorContext.shown(message: typed, context: nil)
    #expect(without.text == "see this" && without.chip == "evil.md")
    // an empty context reads as none
    let empty = EditorContext.shown(message: typed, context: "")
    #expect(empty.text == "see this" && empty.chip == "evil.md")
  }

  /// A file session's message names its file, `[file: $/path]`, above the turn line
  /// (fx-microharness 2.1.1): hidden, with no chip.
  @Test func theFileLineIsHiddenWithNoChip() {
    let shown = { (text: String) in EditorContext.shown(message: text) }
    let alone = shown("summarise this document\n\n[file: $/docs/notes.md]\n[cwd: $/]")
    #expect(alone.text == "summarise this document" && alone.chip == nil)
    let below = shown("again\n\n[file: $/docs/notes.md]\n[cwd: $/docs/]")
    #expect(below.text == "again" && below.chip == nil)
    let session = shown(
      "hi\n\n[session: fx-microharness 2.1.1 (macos/aarch64), provider fake (fake)]\n[file: $/docs/notes.md]\n[cwd: $/]"
    )
    #expect(session.text == "hi" && session.chip == nil)
    // not sent together today; if both come, the editor's chip stays and the file line goes
    let both = shown(
      "make this uppercase\n\n[editor: $/a.md, cursor at 3:1]\n[also open: $/b.md]\n[file: $/a.md]\n[cwd: $/]"
    )
    #expect(both.text == "make this uppercase" && both.chip == "a.md · line 3")
    let viewer = shown("thicker\n\n[viewer: $/docs/c1.svg]\n[file: $/docs/c1.svg]\n[cwd: $/]")
    #expect(viewer.text == "thicker" && viewer.chip == "c1.svg")
    // not the harness's lines: as typed
    let typed = "see\n[file: $/a.md]\n[cwd: $/]"
    #expect(shown(typed).text == typed && shown(typed).chip == nil, "no blank line or session line")
    let noTurn = "see\n\n[file: $/a.md]"
    #expect(shown(noTurn).text == noTurn)
    let notLast = "see\n\n[file: $/a.md]\n[cwd: $/]\nmore]"
    #expect(shown(notLast).text == notLast)
  }

  /// The time line, `[now: …]`, sits directly above `[cwd: …]`: hidden,
  /// and the editor or viewer chip above it still shows.
  @Test func theTimeLineIsHiddenAndTheChipStays() {
    let shown = { (text: String) in EditorContext.shown(message: text) }
    let now = "[now: 2026-11-18 23:41:07+11:00 (Wed)]"
    let alone = shown("fix it\n\n\(now)\n[cwd: $/]")
    #expect(alone.text == "fix it" && alone.chip == nil)
    let file = shown("again\n\n[file: $/docs/notes.md]\n\(now)\n[cwd: $/docs/]")
    #expect(file.text == "again" && file.chip == nil)
    let session = shown("hi\n\n[session: fx-microharness 2.3.1]\n[file: $/a.md]\n\(now)\n[cwd: $/]")
    #expect(session.text == "hi" && session.chip == nil)
    let editor = shown(
      "make this uppercase\n\n[editor: $/a.md, line 2 (2:1–2:16) selected:\n«Hello»]\n[also open: $/b.md]\n\(now)\n[cwd: $/]"
    )
    #expect(editor.text == "make this uppercase" && editor.chip == "a.md · line 2")
    let viewer = shown("thicker\n\n[viewer: $/docs/c1.svg]\n\(now)\n[cwd: $/]")
    #expect(viewer.text == "thicker" && viewer.chip == "c1.svg")
    // an old message, without it
    let old = shown("thicker\n\n[viewer: $/docs/c1.svg]\n[cwd: $/]")
    #expect(old.text == "thicker" && old.chip == "c1.svg")
    // not the harness's lines: as it came
    let typed = "see\n\(now)\n[cwd: $/]"
    #expect(shown(typed).text == typed && shown(typed).chip == nil)
    let mid = "what does [now: x] mean?\n\n[cwd: $/]"
    #expect(shown(mid).text == "what does [now: x] mean?")
    let midLine = "a\n[now: x]\nb"
    #expect(shown(midLine).text == midLine)
  }

  /// The transcript sends the context with a message, only to a MICA that reads it, and
  /// shows the chip MICA's filed message carries.
  /// A queued line takes what `submit` would give it (v1.120.0).
  @MainActor
  @Test func aQueuedLineTakesTheSameContextAndShellAsASubmittedOne() {
    let context = EditorContext.viewer(path: "docs/c1.svg")
    let reads = MicaTranscript()
    reads.apply(
      .message(
        .hello(protocolVersion: 2, version: "1.95.0", features: [MicaFeature.editorContext])))
    let a = reads.queuedLineFields("thicker", editorContext: context, shell: "2")
    #expect(a.editorContext == context && a.shell == nil)
    let b = reads.queuedLineFields("$ ls", editorContext: context, shell: "2")
    #expect(b.editorContext == nil && b.shell == "2")
    #expect(reads.queuedLineFields("$ ls", editorContext: nil, shell: "1").shell == nil)
    #expect(reads.queuedLineFields("/compact", editorContext: context, shell: nil).editorContext == nil)
    let older = MicaTranscript()
    older.apply(.message(.hello(protocolVersion: 2, version: "1.90.0", features: [])))
    #expect(older.queuedLineFields("thicker", editorContext: context, shell: nil).editorContext == nil)
  }

  /// A file agent's transcript takes the context before `hello`: on a queued line and on the
  /// line that wakes it; a `$` line, a `/command` and a folder agent's transcript don't.
  @MainActor
  @Test func aFileAgentTakesTheContextBeforeHello() {
    let context = EditorContext.viewer(path: "docs/c1.svg")
    let file = MicaTranscript()
    file.takesEditorContextBeforeHello = true
    #expect(file.features.isEmpty)
    #expect(file.queuedLineFields("thicker", editorContext: context, shell: nil).editorContext == context)
    #expect(file.queuedLineFields("$ ls", editorContext: context, shell: "2").editorContext == nil)
    #expect(file.queuedLineFields("/compact", editorContext: context, shell: nil).editorContext == nil)
    #expect(file.queuedLineFields("  ", editorContext: context, shell: nil).editorContext == nil)
    file.asleep()
    #expect(file.submit("thicker", editorContext: context) == .line("thicker", editorContext: context))
    file.asleep()
    #expect(file.submit("$ ls", editorContext: context) == .line("$ ls", editorContext: nil))

    let folder = MicaTranscript()
    #expect(folder.queuedLineFields("thicker", editorContext: context, shell: nil).editorContext == nil)
    folder.asleep()
    #expect(folder.submit("thicker", editorContext: context) == .line("thicker", editorContext: nil))
  }

  @MainActor
  @Test func theContextGoesWithAMessageForAMicaThatReadsIt() throws {
    let context = EditorContext.viewer(path: "docs/c1.svg")
    let prompt = MicaMessage.prompt(
      percent: 0, provider: "", conversation: "c")
    let older = MicaTranscript()
    older.apply(.message(.hello(protocolVersion: 2, version: "1.90.0", features: [])))
    older.apply(.message(prompt))
    #expect(!older.readsEditorContext)
    #expect(older.submit("thicker", editorContext: context) == .line("thicker"))

    let transcript = MicaTranscript()
    transcript.apply(
      .message(
        .hello(protocolVersion: 2, version: "1.95.0", features: [MicaFeature.editorContext])))
    #expect(transcript.readsEditorContext)
    for (text, sent) in [
      ("thicker", context), ("", nil), ("/provider glm", nil), ("$ ls", nil),
    ] as [(String, EditorContext?)] {
      transcript.apply(.message(prompt))
      #expect(
        transcript.submit(text, editorContext: context) == .line(text, editorContext: sent), "\(text)")
    }
    transcript.apply(
      .message(
        .entry(
          MicaRecordEntry(
            seq: 9, at: "", body: .user(text: "thicker\n\n[viewer: $/docs/c1.svg]\n[cwd: $/]")))))
    let rows = transcript.entries.map(\.content)
    // "thicker" was drawn when sent and the echo claims that row; the chip follows that row
    let at = try #require(rows.firstIndex(of: .submission("thicker")))
    #expect(Array(rows[at...].prefix(2)) == [.submission("thicker"), .editorContext("c1.svg")])
    #expect(rows.filter { $0 == .submission("thicker") }.count == 1)
  }

  @Test func aSparseContextDecodes() {
    #expect(
      EditorContext(object: ["path": "a.md"]) == EditorContext(path: "a.md"),
      "a missing field reads as null, empty, or editor")
    #expect(EditorContext(object: ["kind": "viewer"]) == nil, "no path")
    #expect(EditorContext(object: ["path": "a", "kind": "new"])?.kind == .editor)
  }

  @Test func everyFieldIsSent() throws {
    let line = MicaInput.line("hi", editorContext: .viewer(path: "a.svg")).wireLine
    let object = try #require(
      try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
    let context = try #require(object["editor_context"] as? [String: Any])
    #expect(
      Set(context.keys)
        == ["kind", "path", "selection", "cursor", "text", "truncated_lines", "also_open", "rev"])
    #expect(context["selection"] is NSNull)
    #expect(MicaInput.line("hi").wireLine == #"{"text":"hi","type":"line"}"#, "none: unchanged")
  }

  @Test func helloNamesTheFeature() throws {
    let lines = try WireTests.fixtureLines().filter { $0.isCatalog && $0.isOutbound }
    let hellos = lines.compactMap { line -> [String]? in
      guard let object = line.wire as? [String: Any],
        case .hello(_, _, let features, _)? = MicaMessage(object: object)
      else { return nil }
      return features
    }
    #expect(hellos.contains { $0.contains(MicaFeature.editorContext) })
  }
}
