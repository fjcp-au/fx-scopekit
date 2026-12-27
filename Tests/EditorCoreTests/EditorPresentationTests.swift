#if canImport(Observation)
  import Foundation
  import MicroProtocol
  import Testing

  @testable import EditorCore

  /// The words an editor says, the merge's choices and the caret and jump models, over a
  /// document driven by the fixture's frames.
  @MainActor
  struct EditorPresentationTests {
    private static let content =
      ##"{"type":"editor-content","rev":1,"path":"docs/notes.md","media_type":"text/markdown","length":8,"size":8,"sha256":"aa","modified":"2026-11-12T23:40:00+11:00","chunk":0,"chunks":1,"data":"# Notes\n"}"##

    private func document(role: String = "writer", state: String = #""state":"ok""#) -> EditorDocument {
      let document = EditorDocument(prefix: "t")
      document.send = { _ in }
      for line in [
        #"{"type":"editor-state",\#(state),"rev":1,"saved_rev":1}"#,
        #"{"type":"editor-role","role":"\#(role)"}"#, Self.content,
      ] {
        document.take(EditorEvent(line: line)!)
      }
      return document
    }

    private func take(_ document: EditorDocument, _ line: String) {
      document.take(EditorEvent(line: line)!)
    }

    // MARK: - The banner

    @Test func aWriterWithNothingWrongHasNoBanner() {
      #expect(EditorBanner(document()) == nil)
    }

    @Test func aReaderSaysItIsReadOnlyInDeviceNeutralWords() throws {
      let banner = try #require(EditorBanner(document(role: "reader")))
      #expect(banner == .reader)
      #expect(banner.text == "Another device or window is editing this file: this view is read only.")
      #expect(banner.symbol == "eye")
      #expect(!banner.offersSave)
      #expect(banner.rule == nil)
    }

    @Test func noTextNoBanner() {
      let document = EditorDocument(prefix: "t")
      take(document, #"{"type":"editor-state","state":"refused","rev":0,"saved_rev":0}"#)
      #expect(EditorBanner(document) == nil)
    }

    @Test func aMissingFileOffersSaveAgain() throws {
      let document = document()
      take(document, #"{"type":"editor-state","state":"missing","rev":1,"saved_rev":1}"#)
      let banner = try #require(EditorBanner(document))
      #expect(banner == .missing)
      #expect(banner.offersSave)
    }

    @Test func aFailedSaveSaysWhyAndOffersSaveAgain() throws {
      let document = document()
      take(
        document,
        #"{"type":"editor-state","state":"save-failed","detail":{"message":"No space left on device"},"rev":1,"saved_rev":1}"#
      )
      let banner = try #require(EditorBanner(document))
      #expect(banner == .saveFailed("No space left on device"))
      #expect(banner.offersSave)
      #expect(banner.text == "The last save failed: No space left on device Your edits are kept.")
    }

    @Test func aReadOnlyFileShowsItsRule() throws {
      let document = document()
      take(
        document,
        #"{"type":"editor-state","state":"read-only","detail":{"message":"no","rule":"deny files-write ~/x"},"rev":1,"saved_rev":1}"#
      )
      let banner = try #require(EditorBanner(document))
      #expect(banner == .readOnly("deny files-write ~/x"))
      #expect(banner.rule == "deny files-write ~/x")
      #expect(!banner.offersSave)
    }

    @Test func everyBannerHasASymbolAndWords() {
      let all: [EditorBanner] = [.reader, .readerMerging, .missing, .saveFailed("x"), .readOnly("")]
      for banner in all {
        #expect(!banner.symbol.isEmpty)
        #expect(!banner.text.isEmpty)
      }
    }

    // MARK: - The status

    @Test func theStatusFollowsTheState() {
      let writer = document()
      #expect(EditorPresentation.status(writer) == "Saved")
      #expect(writer.edit([EditorChange(from: 8, to: 8, text: "x")]))
      #expect(EditorPresentation.status(writer) == "Edited")
      #expect(EditorPresentation.status(document(role: "reader")) == "Read only")
      #expect(EditorPresentation.status(EditorDocument(prefix: "t")) == "")
    }

    @Test func theStatusNamesAFailedSaveAndAMissingFile() {
      let document = document()
      take(document, #"{"type":"editor-state","state":"missing","rev":1,"saved_rev":1}"#)
      #expect(EditorPresentation.status(document) == "Not on disk")
      take(document, #"{"type":"editor-state","state":"save-failed","rev":1,"saved_rev":1}"#)
      #expect(EditorPresentation.status(document) == "Not saved")
    }

    // MARK: - The notices

    @Test func aNoticeUsesTheHarnessWordsWhenItHasThem() {
      let words = EditorPresentation.notice(.refused, detail: ViewerDetail(message: "no, thanks"))
      #expect(words.title == "Not allowed")
      #expect(words.text == "no, thanks")
      #expect(words.symbol == "hand.raised")
    }

    @Test func aNoticeFallsBackToItsOwnWords() {
      #expect(EditorPresentation.notice(.missing, detail: ViewerDetail()).title == "File not found")
      #expect(EditorPresentation.notice(.notText, detail: ViewerDetail()).title == "Not a text file")
      #expect(EditorPresentation.notice(.error, detail: ViewerDetail()).title == "Can't edit this file")
    }

    @Test func tooLargeSaysTheSizeAndTheCap() {
      let words = EditorPresentation.notice(
        .tooLarge, detail: ViewerDetail(size: 5_000_000, cap: 1_000_000))
      #expect(words.title == "Too large to edit")
      #expect(words.text.contains(EditorPresentation.size(5_000_000)))
      #expect(words.text.contains(EditorPresentation.size(1_000_000)))
    }

    @Test func aTimeThatCantBeReadIsShownAsIs() {
      #expect(EditorPresentation.time("not a time") == "not a time")
      #expect(!EditorPresentation.time("2026-11-12T23:41:00+11:00").isEmpty)
      #expect(!EditorPresentation.time("2026-11-12T23:41:00.250+11:00").contains("T"))
    }

    // MARK: - The merge's choices

    private func merge() throws -> EditorMerge {
      let document = document()
      take(document, #"{"type":"editor-state","state":"merging","rev":1,"saved_rev":0}"#)
      take(
        document,
        ##"{"type":"editor-merge","yours_rev":1,"sha256":"85f8","modified":"2026-11-12T23:41:00+11:00","length":9,"differences":[{"yours":{"from":0,"to":8},"disk":{"from":0,"to":9}}],"chunk":0,"chunks":1,"data":"# Notes!\n"}"##
      )
      return try #require(document.merge)
    }

    @Test func aNewMergeStartsAllYoursAtTheFirstDifference() throws {
      let merge = try merge()
      let choices = EditorMergeChoices()
      #expect(choices.choices(in: merge).isEmpty)
      #expect(choices.current(in: merge) == 0)
    }

    @Test func choicesAndTheCurrentDifferenceAreKept() throws {
      let merge = try merge()
      let choices = EditorMergeChoices()
      choices.set(.disk, at: 0, in: merge)
      choices.setCurrent(2, in: merge)
      #expect(choices.choices(in: merge) == [0: .disk])
      #expect(choices.current(in: merge) == 2)
    }

    @Test func aDifferentMergeStartsAfresh() throws {
      let first = try merge()
      var second = first
      second.sha256 = "other"
      let choices = EditorMergeChoices()
      choices.set(.disk, at: 0, in: first)
      choices.setCurrent(1, in: first)
      #expect(choices.choices(in: second).isEmpty)
      #expect(choices.current(in: second) == 0)
      choices.set(.yours, at: 0, in: second)
      #expect(choices.choices(in: first).isEmpty, "the earlier merge's choices are gone")
    }

    // MARK: - The caret and the jump bar

    @Test func theJumpTakesWhatIsTypedAndSaysWhenItIsWrong() {
      let jump = EditorJump()
      #expect(!jump.isShown)
      jump.show()
      #expect(jump.isShown)
      #expect(jump.focusRequest == 1)
      jump.show()
      #expect(jump.focusRequest == 2, "a second ⌘J refocuses")
      jump.entry = "42:7"
      #expect(jump.place == EditorPlace(line: 42, column: 7))
      #expect(!jump.isInvalid)
      jump.entry = "x"
      #expect(jump.place == nil)
      #expect(jump.isInvalid)
      jump.hide()
      #expect(!jump.isShown)
      #expect(jump.entry.isEmpty)
    }

    @Test func theCaretStartsEmpty() {
      let caret = EditorCaret()
      #expect(caret.position == nil)
      #expect(caret.lineEndings == nil)
    }
  }
#endif
