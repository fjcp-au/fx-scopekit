import Foundation
import Testing

@testable import MicroProtocol

/// The editor protocol against its owner's fixture (`Fixtures/v2/editor.jsonl`, a copy
/// of fx-microprotocol's `docs/fixtures/editor.jsonl`; `FixtureDriftTests` keeps it in
/// step): one conversation between a front end and an edit-file process, each line
/// `{"dir": "down" | "up", "wire"}`.
struct EditorTests {
  static func lines() throws -> [(isDown: Bool, wire: [String: Any])] {
    let text = try String(contentsOf: WireTests.fixture("v2/editor.jsonl"), encoding: .utf8)
    return try text.split(separator: "\n").map { line in
      let object = try #require(
        try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
      return (object["dir"] as? String == "down", try #require(object["wire"] as? [String: Any]))
    }
  }

  static func down() throws -> [EditorEvent] {
    try lines().filter(\.isDown).map { try #require(EditorEvent(object: $0.wire)) }
  }

  @Test func everyDownFrameDecodes() throws {
    let events = try Self.down()
    #expect(!events.isEmpty)
    for event in events {
      if case .unknown(let type) = event { Issue.record("not decoded: \(type)") }
    }
  }

  @Test func theStates() throws {
    let events = try Self.down()
    #expect(events.first == .state(.ok, rev: 1, savedRev: 1))
    #expect(events.contains(.state(.ok, rev: 4, savedRev: 4, tag: "c1")))
    #expect(
      events.contains(
        .state(
          .merging, detail: ViewerDetail(message: "Changed on disk while your edits waited"),
          rev: 5, savedRev: 4, tag: "h2")),
      "a save while a merge waits is answered with the merging state")
    #expect(
      events.contains(
        .state(
          .merging, detail: ViewerDetail(message: "Changed on disk while your edits waited"),
          rev: 5, savedRev: 4)))
    #expect(
      events.contains(
        .state(
          .saveFailed, detail: ViewerDetail(message: "No space left on device"), rev: 7,
          savedRev: 6)))
    #expect(
      events.contains(
        .state(
          .readOnly,
          detail: ViewerDetail(
            message: "the sandbox rules don't let this microspace write it",
            rule: "deny files-write $/docs/"), rev: 8, savedRev: 8)))
    #expect(
      events.contains(
        .state(
          .tooLarge,
          detail: ViewerDetail(
            message: "6.2 MB is over the 5 MiB cap", size: 6_200_000, cap: 5_242_880), rev: 0,
          savedRev: 0)))
    #expect(EditorState(wire: "something-new") == .error, "a newer state reads as error")
    #expect(EditorState.missing.editable && EditorState.saveFailed.editable)
    #expect(!EditorState.readOnly.editable && !EditorState.merging.editable)
    #expect(EditorState.notText.offersViewer && EditorState.tooLarge.offersViewer)
  }

  @Test func theRolesChangesAndRefusals() throws {
    let events = try Self.down()
    #expect(events.contains(.role(.writer)))
    #expect(events.contains(.role(.reader)))
    #expect(
      events.contains(
        .changes(
          rev: 4, baseRev: 3, changes: [EditorChange(from: 21, to: 21, text: "Agent line.\n")],
          origin: .disk)))
    #expect(events.contains(.editRefused(reason: .stale, baseRev: 3, rev: 4, tag: "e1")))
    #expect(events.contains(.editRefused(reason: .notEditable, baseRev: 5, rev: 5, tag: "e2")))
    #expect(
      events.contains(
        .saved(
          rev: 4, sha256: "2f4afa0385ce09580505220e84e51eefab53ea99cd69fd269b6497da94d5281e",
          modified: "2026-11-12T23:40:09+11:00", tag: "h1")))
  }

  /// The file sessions' additions (fx-microprotocol 1.94.0): the selection both ways,
  /// and the conversation's edits.
  @Test func theSelectionAndTheConversationsEdits() throws {
    let events = try Self.down()
    let span = EditorSpan(from: 11, to: 23)
    #expect(events.contains(.selection(rev: 7, selection: span, origin: .writer)))
    #expect(events.contains(.selection(rev: 7, selection: span, origin: .writer, tag: "mica/f1")))
    #expect(
      events.contains(
        .changes(
          rev: 8, baseRev: 7, changes: [EditorChange(from: 11, to: 23, text: "Hello, everyone")],
          origin: .conversation)))
    #expect(
      events.contains(
        .selection(rev: 8, selection: EditorSpan(from: 11, to: 26), origin: .conversation)))
    #expect(EditorOrigin(wire: "something-new") == .disk, "a newer origin reads as disk")
    // The end of a refresh's answer (fx-microprotocol 1.95.0).
    #expect(events.contains(.refreshed(rev: 4, tag: "c1")))
    #expect(events.contains(.refreshed(rev: 7, tag: "mica/f1")))
    // A move (fx-microprotocol 1.95.0): the editor follows the file, its text kept.
    #expect(
      events.contains(
        .retargeted(from: "docs/notes.md", path: "docs/meeting-notes.md", rev: 8, tag: "h/m1")))
    #expect(
      events.contains(
        .diagnostic(
          text: "the viewer takes no editor-edit: write the file with write-file", tag: "mica/f9")))
  }

  /// The fixture's up frames are exactly what this build writes.
  @Test func everyUpFrameIsOneWeWrite() throws {
    let up = try Self.lines().filter { !$0.isDown }.map(\.wire)
    let ours: [EditorInput] = [
      .edit(baseRev: 1, changes: [EditorChange(from: 8, to: 8, text: "Hello, wörld 👋\n")]),
      .edit(
        baseRev: 2,
        changes: [EditorChange(from: 15, to: 20, text: "world"), EditorChange(from: 20, to: 23)]),
      .edit(baseRev: 3, changes: [EditorChange(from: 21, to: 21, text: "More.\n")], tag: "e1"),
      .refresh(tag: "c1"),
      .takeOver(tag: "t1"),
      .save(tag: "h1", ifPresent: true),
      .edit(baseRev: 4, changes: [EditorChange(from: 0, to: 7, text: "# My notes")]),
      .edit(baseRev: 5, changes: [EditorChange(from: 36, to: 36, text: "x")], tag: "e2"),
      .save(tag: "h2"),
      .resolve(
        sha256: "85f8682d37638b5b0d3692fe3eb79a54f98b5c17ffcf92bd9d97ee824c580b71",
        data: "# My notes\nHello, world\nAgent line, edited.\n"),
      .save(tag: "s1"),
      .edit(baseRev: 6, changes: [EditorChange(from: 44, to: 44, text: "x")]),
      .save(tag: "s2"),
      .select(rev: 7, selection: EditorSpan(from: 11, to: 23)),
      .refresh(tag: "mica/f1"),
      .edit(
        baseRev: 7, changes: [EditorChange(from: 11, to: 23, text: "Hello, everyone")],
        origin: .conversation, tag: "mica/f2"),
      .select(
        rev: 8, selection: EditorSpan(from: 11, to: 26), origin: .conversation, tag: "mica/f3"),
      .retarget(path: "docs/meeting-notes.md", tag: "h/m1"),
    ]
    #expect(up.count == ours.count)
    for (wire, input) in zip(up, ours) {
      let written = try #require(
        try JSONSerialization.jsonObject(with: Data(input.wireLine.utf8)) as? [String: Any])
      #expect(NSDictionary(dictionary: written).isEqual(to: wire), "\(input)")
      #expect(EditorInput(object: wire) == input, "decodes too (a view-input's payload)")
    }
  }

  @Test func theStartPayload() {
    #expect(Editor.startPayload(path: "docs/notes.md") == #"{"path":"docs/notes.md"}"#)
  }

  /// The fixture's text, step by step: each change applied in order, the emoji's
  /// surrogate pair counted as two, ends where the refresh's content says.
  @Test func theChangesMakeTheContentsText() throws {
    let text = NSMutableString()
    for event in try Self.down() {
      switch event {
      case .content(let chunk) where chunk.rev == 1: text.setString(chunk.data)
      case .changes(let rev, _, let changes, _) where rev <= 4:
        #expect(EditorChange.apply(changes, to: text))
      case .content(let chunk) where chunk.rev == 4:
        #expect(text as String == chunk.data)
        #expect(text.length == chunk.length)
      default: break
      }
    }
  }

  @Test func aChangeOutsideTheTextOrInsideACharacterIsRefusedWhole() {
    let text = NSMutableString(string: "a👋b")
    #expect(!EditorChange.apply([EditorChange(from: 2, to: 2, text: "x")], to: text))
    #expect(!EditorChange.apply([EditorChange(from: 0, to: 9)], to: text))
    #expect(!EditorChange.apply([EditorChange(from: 3, to: 1)], to: text))
    #expect(
      !EditorChange.apply(
        [EditorChange(from: 0, to: 1, text: "A"), EditorChange(from: 2, to: 3)], to: text),
      "the first change isn't kept when the second fails")
    #expect(text as String == "a👋b")
    #expect(EditorChange.apply([EditorChange(from: 1, to: 3, text: "-")], to: text))
    #expect(text as String == "a-b")
  }

  @Test func chunksNeverSplitACharacter() {
    #expect(Editor.chunks("") == [""])
    #expect(Editor.chunks("abc", limit: 2) == ["ab", "c"])
    // "ö" is two bytes of UTF-8 and "👋" four: neither is split.
    #expect(Editor.chunks("aö👋", limit: 3) == ["aö", "👋"])
    #expect(Editor.chunks("👋", limit: 2) == ["👋"], "a character over the limit stands alone")
    let frames = EditorInput.resolve(sha256: "s", text: String(repeating: "x", count: 5))
    #expect(frames.count == 1)
  }

  @Test func theAssemblyGathersChunksInOrder() {
    var assembly = EditorAssembly()
    func chunk(_ index: Int, of count: Int, _ data: String, rev: Int = 2) -> EditorContentChunk {
      EditorContentChunk(
        rev: rev, path: "a.txt", mediaType: "text/plain", length: 6, size: 6, sha256: "s",
        modified: "", chunk: index, chunks: count, data: data)
    }
    #expect(assembly.take(chunk(0, of: 2, "abc")) == nil)
    let whole = assembly.take(chunk(1, of: 2, "def"))
    #expect(whole?.data == "abcdef")
    #expect(whole?.chunks == 1)
    #expect(assembly.take(chunk(1, of: 2, "def")) == nil, "a gap gathers nothing")
    #expect(assembly.take(chunk(0, of: 2, "abc")) == nil)
    #expect(assembly.take(chunk(1, of: 2, "def", rev: 3)) == nil, "another revision's chunk")
  }

  // MICA's side: `open-file-editor`, and the line it leaves in the transcript.

  @Test func openFileEditorDecodes() {
    #expect(
      MicaMessage(line: #"{"type":"open-file-editor","path":"docs/notes.md"}"#)
        == .openFileEditor(path: "docs/notes.md"))
    #expect(MicaMessage(line: #"{"type":"open-file-editor"}"#) == .unknown(type: "open-file-editor"))
  }

  /// The event draws no row; the harness's own notice is the line, so one open is one row.
  @MainActor @Test func oneEditorOpenIsOneRowWithTheLink() throws {
    let transcript = MicaTranscript()
    transcript.apply(.message(.openFileEditor(path: "docs/notes.md")))
    #expect(transcript.entries.isEmpty, "the event itself draws nothing")
    transcript.apply(
      .message(
        try #require(MicaMessage(
          line:
            #"{"type":"notice","text":"Opened an editor: docs/notes.md","voice":"harness","blank_after":false}"#
        ))))
    #expect(transcript.entries.count == 1)
    let content = try #require(transcript.entries.last?.content)
    #expect(content == .notice("Opened an editor: docs/notes.md", .harness, nil))
    #expect(MicaTranscript.editorPath(ofNotice: content) == "docs/notes.md")
    #expect(MicaTranscript.viewerPath(ofNotice: content) == nil, "not a viewer's line")
    #expect(MicaTranscript.editorPath(ofNotice: .notice("Opened a viewer: a.md", .harness, .info)) == nil)
    #expect(MicaTranscript.editorPath(ofNotice: .answer("Opened an editor: a.md")) == nil)
  }

  /// The fixture's merge: its first difference kept, the disk's second taken, is the
  /// text the fixture's resolve sends.
  @Test func theMergesChoicesMakeTheResolvedText() throws {
    var assembly = EditorAssembly()
    var merge: EditorMerge?
    for event in try Self.down() {
      if case .merge(let chunk) = event { merge = assembly.take(chunk) }
    }
    let found = try #require(merge)
    #expect(found.differences.count == 2)
    let yours = "# My notes\nHello, world\nAgent line.\n"
    #expect(
      found.merged(yours: yours, choices: [1: .disk])
        == "# My notes\nHello, world\nAgent line, edited.\n")
    #expect(found.merged(yours: yours, choices: [:]) == yours, "yours where no choice")
    #expect(
      found.merged(yours: yours, choices: [0: .disk, 1: .disk]) == found.disk,
      "every difference from the disk is the disk's text")
  }
}
