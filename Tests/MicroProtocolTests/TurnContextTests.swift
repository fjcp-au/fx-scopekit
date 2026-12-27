import Foundation
import MacsSharedCore
import MicroProtocol
import Testing

/// `TurnContext`: the Swift port of fx-microprotocol 5.17.0's `context::notes` and
/// `context::split_legacy`, and what a transcript draws of an entry with them. The cases of
/// `notes` and `split_legacy` are copied from `crates/microprotocol/src/context.rs`'s tests
/// (`the_notes_a_front_end_shows_are_the_resumed_and_restart_lines`,
/// `a_legacy_entrys_lines_are_split_off_its_text`); keep them in step.
@MainActor
struct TurnContextTests {
  // MARK: notes

  @Test func theShellsNoteIsOneAFrontEndShows() {
    let note = "[shells resumed: dev (npm run dev); tests (make test)]"
    let context = "[now: 1]\n\(note)\n[cwd: $/]"
    #expect(TurnContext.notes(context) == [note])
    #expect(TurnContext.shown(message: "hi", context: context).chip == nil)
  }

  @Test func theNotesAFrontEndShowsAreTheResumedAndRestartLines() {
    let resumed =
      "[resumed: FXMacroscope was relaunched at 09:09:41+11:00; your turn was cut off. No call was running. Carry on with what you were doing.]"
    let context =
      "[session: fx-microharness v3.10.0]\n[started by: arch, role: coding]\n\(resumed)\n[now: 2026-11-23 09:10:00+11:00 (Mon)]\n[restart: reinstalled]\n[cwd: $/]"
    #expect(TurnContext.notes(context) == [resumed, "[restart: reinstalled]"])
    #expect(TurnContext.notes("[now: 1]\n[cwd: $/]").isEmpty)
    #expect(TurnContext.notes("").isEmpty)
    // a line that merely mentions one is not one
    #expect(TurnContext.notes("[now: 1]\nsee [resumed: x]").isEmpty)
    // one that does not end its bracket is not one
    #expect(TurnContext.notes("[resumed: x").isEmpty)
  }

  @Test func aPlaceLineIsANoteInEveryFormItTakes() {
    // mitp 6.14.0: the `[place: …]` lines are notes, so a transcript shows them
    let precise =
      "[place: -35.28100, 149.12800 (±12 m); Canberra, Australian Capital Territory, Australia; time zone Australia/Perth; from the iPhone at 22:41+08:00]"
    let zone = "[place: time zone Australia/Perth; from the iPhone at 22:41+08:00]"
    let stale = "[place: no longer known; the iPhone last reported at 22:41+08:00]"
    let off = "[place: no longer shared]"
    for line in [precise, zone, stale, off] {
      #expect(TurnContext.notes("[now: 1]\n\(line)\n[cwd: $/]") == [line], "\(line)")
    }
    #expect(TurnContext.notes("[now: 1]\nsee [place: x]").isEmpty, "a mention is not a note")
    #expect(TurnContext.notes("[place: x").isEmpty, "no closing bracket")
    #expect(Place.notePrefix == TurnContext.placeNotePrefix)
  }

  @Test func aHarnessLineFoldedToOneLineCannotStartANote() {
    // Rust: `notes(&harness_line("a\n[resumed: x]"))` is empty, as `harness_line` folds its text
    #expect(TurnContext.notes("[harness: a [resumed: x]]").isEmpty)
  }

  @Test func aLineEndingsCarriageReturnIsDropped() {
    #expect(TurnContext.notes("[restart: x]\r\n[cwd: $/]\r\n") == ["[restart: x]"])
  }

  // MARK: split_legacy

  private func split(_ text: String) -> (String, String?) {
    let result = TurnContext.splitLegacy(text)
    return (result.text, result.lines)
  }

  @Test func aLegacyEntrysLinesAreSplitOffItsText() {
    #expect(split("hello\n\n[cwd: $/]") == ("hello", "[cwd: $/]"))
    #expect(
      split("hello\n\n[session: v3, p, m]\n[cwd: $/docs/]")
        == ("hello", "[session: v3, p, m]\n[cwd: $/docs/]"))
    #expect(
      split("a\nb\n\n[file: $/n.md]\n[now: 2026-11-18 23:41:07+11:00 (Wed)]\n[cwd: $/]")
        == ("a\nb", "[file: $/n.md]\n[now: 2026-11-18 23:41:07+11:00 (Wed)]\n[cwd: $/]"))
    // an editor block with selected text spans lines, and the `also open` line after it
    let editor = "[editor: $/a.rs, lines 3-4 (2 lines) selected:\n«one\n[two]»]\n[also open: $/b.rs]"
    #expect(split("look\n\n\(editor)\n[cwd: $/]") == ("look", "\(editor)\n[cwd: $/]"))
    #expect(
      split("x\n\n[viewer: $/a.svg]\n[cwd: $/]").1 == "[viewer: $/a.svg]\n[cwd: $/]")
  }

  @Test func textThatIsNotTheHarnessLinesIsLeftWhole() {
    // not the harness's lines: no turn line last, no blank line before them, or all lines and no words
    #expect(split("hello") == ("hello", nil))
    #expect(split("hello\n[cwd: $/]") == ("hello\n[cwd: $/]", nil))
    #expect(split("hello\n\n[cwd: $/] and more") == ("hello\n\n[cwd: $/] and more", nil))
    #expect(split("[cwd: $/]") == ("[cwd: $/]", nil))
    #expect(split("") == ("", nil))
    #expect(split("a\n[now: 1]\n[cwd: $/]") == ("a\n[now: 1]\n[cwd: $/]", nil))
  }

  @Test func theNotesInALegacyEntryComeOffToo() {
    let text = "go\n\n[session: v3]\n[resumed: cut off]\n[now: 1]\n[cwd: $/]"
    #expect(split(text) == ("go", "[session: v3]\n[resumed: cut off]\n[now: 1]\n[cwd: $/]"))
  }

  // MARK: What an entry shows

  @Test func anEntryWithAContextIsItsTextAsTypedWithItsChipAndNotes() {
    let shown = TurnContext.shown(
      message: "run the tests\n\n[cwd: $/docs/]",
      context:
        "[editor: $/src/a.rs, cursor at 7:1]\n[resumed: cut off]\n[now: 2026-11-19 09:00:00+11:00 (Thu)]\n[cwd: $/]"
    )
    #expect(shown.text == "run the tests\n\n[cwd: $/docs/]")
    #expect(shown.chip == "a.rs · line 7")
    #expect(shown.notes == ["[resumed: cut off]"])
  }

  @Test func theSelectedTextOfAnEditorBlockIsNeverTakenForRoutineLines() {
    // the selected text holds lines that look like routine lines and a note
    let block = "[editor: $/a.rs, lines 3-5 (3 lines) selected:\n«one\n[now: x]\n[restart: y]»]"
    let control = TurnContext.shown(message: "go", context: "\(block)\n[cwd: $/]")
    #expect(control.chip != nil)
    let shown = TurnContext.shown(
      message: "go", context: "\(block)\n[restart: reinstalled]\n[cwd: $/]")
    #expect(shown.chip == control.chip, "the block stays whole, so the chip is read as without the note")
    // `notes` reads lines, as the Rust one does, so a selected line that starts like a note and
    // ends `]` is listed too (the last one ends `»]`, which ends `]`): the same as the Rust code
    #expect(shown.notes == ["[restart: y]»]", "[restart: reinstalled]"])
    let lone = "[editor: $/a.rs, lines 3-4 (2 lines) selected:\n«one\n[restart: y]\n[two]»]"
    #expect(
      TurnContext.shown(message: "go", context: "\(lone)\n[cwd: $/]").notes == ["[restart: y]"],
      "inside the selection, as in the Rust code")
    // a path with a « in a viewer line does not start a selection
    let viewer = TurnContext.shown(
      message: "go", context: "[viewer: $/a«b.svg]\n[restart: reinstalled]\n[cwd: $/]")
    #expect(viewer.chip != nil)
  }

  @Test func anEntryWithNoContextHasItsLinesParsedOffItsText() {
    let shown = TurnContext.shown(
      message: "go\n\n[session: v3]\n[restart: reinstalled]\n[now: 1]\n[cwd: $/]", context: nil)
    #expect(shown.text == "go")
    #expect(shown.chip == nil)
    #expect(shown.notes == ["[restart: reinstalled]"])
    let editor = TurnContext.shown(
      message: "look\n\n[editor: $/a.rs, cursor at 3:1]\n[cwd: $/]", context: "")
    #expect(editor.text == "look")
    #expect(editor.chip == "a.rs · line 3")
    #expect(TurnContext.shown(message: "plain", context: nil).text == "plain")
    #expect(TurnContext.shown(message: "plain", context: nil).notes.isEmpty)
  }

  // MARK: In a transcript

  private func running() -> MicaTranscript {
    let transcript = MicaTranscript()
    transcript.started()
    return transcript
  }

  private func entry(_ json: String) -> MicaRecordEntry? {
    guard case .entry(let entry)? = MicaMessage(line: #"{"type":"entry","entry":"#.appending(json) + "}")
    else { return nil }
    return entry
  }

  @Test func aLiveEntryDrawsItsNotesAsHarnessRowsUnderTheMessage() throws {
    let entry = try #require(
      entry(
        #"{"kind":"user","seq":9,"at":"t","text":"Carry on.","origin":"harness","context":"[resumed: cut off]\n[now: 1]\n[cwd: $/]"}"#
      ))
    let t = running()
    t.apply(.message(.entry(entry)))
    #expect(
      t.entries.map(\.content) == [
        .harnessLine("Carry on.", origin: "harness"), MicaTranscript.noteRow("[resumed: cut off]"),
      ])
    #expect(MicaTranscript.noteRow("[resumed: cut off]") == .notice("[resumed: cut off]", .harness, .info))
  }

  @Test func theRoutineLinesStayHidden() throws {
    let entry = try #require(
      entry(
        #"{"kind":"user","seq":9,"at":"t","text":"hi","context":"[session: v3]\n[started by: arch, role: coding]\n[now: 1]\n[cwd: $/]"}"#
      ))
    let t = running()
    t.apply(.message(.entry(entry)))
    #expect(t.entries.map(\.content) == [.submission("hi")])
  }

  @Test func aHarnessEntryWithNoWordsDrawsOnlyItsNotes() {
    let record = MicaRecordEntry(
      seq: 5, at: "", body: .user(text: ""), origin: "harness",
      context: "[restart: reinstalled]\n[now: 1]")
    var rows: [MicaTranscript.Content] = []
    MicaReplay.draw(record, into: &rows)
    #expect(rows == [MicaTranscript.noteRow("[restart: reinstalled]")], "never an empty message row")
    let t = running()
    t.apply(.message(.entry(record)))
    #expect(t.entries.map(\.content) == rows)
    var bare: [MicaTranscript.Content] = []
    MicaReplay.draw(
      MicaRecordEntry(seq: 6, at: "", body: .user(text: ""), origin: "mail", context: "[now: 1]"),
      into: &bare)
    #expect(bare.isEmpty, "a harness line with nothing to say draws nothing")
  }

  @Test func aReplayedEntryDrawsTheSameRowsAsALiveOne() throws {
    let record = try #require(
      entry(
        #"{"kind":"user","seq":9,"at":"t","text":"go","context":"[editor: $/a.rs, cursor at 3:1]\n[restart: reinstalled]\n[cwd: $/]"}"#
      ))
    var rows: [MicaTranscript.Content] = []
    MicaReplay.draw(record, into: &rows)
    #expect(
      rows == [
        .submission("go"), .editorContext("a.rs · line 3"),
        MicaTranscript.noteRow("[restart: reinstalled]"),
      ])
    let t = running()
    t.apply(.message(.entry(record)))
    #expect(t.entries.map(\.content) == rows)
  }

  @Test func aPreFourThreeEntryShowsItsNotesAndLosesItsLines() {
    var rows: [MicaTranscript.Content] = []
    MicaReplay.draw(
      MicaRecordEntry(
        seq: 1, at: "",
        body: .user(text: "go\n\n[session: v3]\n[resumed: cut off]\n[now: 1]\n[cwd: $/docs/]")),
      into: &rows)
    #expect(rows == [.submission("go"), MicaTranscript.noteRow("[resumed: cut off]")])
  }

  // MARK: The unpause reply

  @Test func unpauseIsAFeatureAndALine() {
    #expect(MicaFeature.unpause == "unpause")
    #expect(MicaInput.unpause.wireLine == #"{"type":"unpause"}"#)
    let t = running()
    t.apply(.message(.hello(protocolVersion: 2, version: "5.17.0", features: [MicaFeature.pause])))
    #expect(t.acceptsPause)
    #expect(!t.acceptsUnpause, "a MICA from before names pause only")
    let u = running()
    u.apply(
      .message(
        .hello(
          protocolVersion: 2, version: "5.17.0", features: [MicaFeature.pause, MicaFeature.unpause])))
    #expect(u.acceptsUnpause)
  }
}
