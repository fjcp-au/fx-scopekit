import Foundation
import MicroProtocol
import Testing

/// Which family an `event` payload belongs to, and the typed frame it holds.
struct SessionFrameTests {
  static let viewerState = #"{"type":"viewer-state","state":"ok"}"#
  static let editorState = #"{"type":"editor-state","state":"ready","rev":1,"saved_rev":1}"#
  static let shellOutput = #"{"type":"shell-output","shell":"main","data":"aGk="}"#

  @Test func aViewerFrameIsTheViewersAndMatchesWhatTheEventTypeReads() {
    let frame = SessionFrame(payload: Self.viewerState)
    #expect(frame == .viewer(ViewerEvent(line: Self.viewerState)!))
    #expect(frame.isViewFrame && !frame.isShellFrame)
  }

  @Test func anEditorFrameIsTheEditorsAndMatchesWhatTheEventTypeReads() {
    let frame = SessionFrame(payload: Self.editorState)
    #expect(frame == .editor(EditorEvent(line: Self.editorState)!))
    #expect(frame.isViewFrame)
  }

  @Test func aNewerViewFrameIsStillTheViewsAndUnknownInside() {
    #expect(
      SessionFrame(payload: #"{"type":"viewer-hologram"}"#)
        == .viewer(.unknown(type: "viewer-hologram")))
    #expect(
      SessionFrame(payload: #"{"type":"editor-hologram"}"#)
        == .editor(.unknown(type: "editor-hologram")))
    // A known type missing its fields reads as unknown too: skipped, not MICA's.
    #expect(
      SessionFrame(payload: #"{"type":"viewer-state"}"#) == .viewer(.unknown(type: "viewer-state")))
  }

  @Test func aShellFrameIsTheShellsAndANewerOneIsSkippedNotMicas() {
    let frame = SessionFrame(payload: Self.shellOutput)
    #expect(frame == .shell(.output(shell: "main", data: Data("hi".utf8))))
    #expect(frame.isShellFrame && !frame.isViewFrame)
    #expect(
      SessionFrame(payload: #"{"type":"shell-newer","shell":"main"}"#)
        == .shellSkipped(type: "shell-newer"))
    #expect(
      SessionFrame(payload: #"{"type":"shell-output","shell":"main"}"#)
        == .shellSkipped(type: "shell-output"))
    #expect(SessionFrame(payload: #"{"type":"shell-newer"}"#).isShellFrame)
  }

  @Test func micasLinesStayMicas() {
    // MICA's own `shell` gate isn't a shell frame, nor `shell-run`'s neighbours without the dash.
    for line in [
      #"{"type":"shell","command":"ls","id":"1"}"#,
      #"{"type":"output","text":"a viewer-state and \"shell-x\" inside text"}"#,
      #"{"type":"assistant","text":"hi"}"#,
      "not json",
      "",
      "[1,2]",
      #"{"no":"type"}"#,
      #"{"type":7,"x":"\"viewer-"}"#,
    ] {
      let frame = SessionFrame(payload: line)
      #expect(frame == .mica(line), "\(line)")
      #expect(!frame.isViewFrame && !frame.isShellFrame)
    }
  }

  @Test func theFamilyIsByThePrefixOfTheType() {
    // The words appearing elsewhere in the line don't make it a view's.
    let line = #"{"type":"assistant","text":"\"viewer-state\" is a frame"}"#
    #expect(SessionFrame(payload: line) == .mica(line))
  }
}
