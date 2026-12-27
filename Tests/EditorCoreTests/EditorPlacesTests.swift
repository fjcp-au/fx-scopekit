import Foundation
import Testing

@testable import EditorCore

/// Places (v1.96.0): ⌘J's entry, a link's line, where each lands, the header's position,
/// and the transcript's file links.
@MainActor
struct EditorPlacesTests {
  // MARK: - Reading places

  @Test func jumpTakesALineOrALineAndAColumn() {
    #expect(EditorPlaces.parseJump("42") == EditorPlace(line: 42))
    #expect(EditorPlaces.parseJump(" 42 : 17 ") == EditorPlace(line: 42, column: 17))
    for bad in ["", "x", "0", "-3", "4:", "4:0", "1:2:3", "4.5"] {
      #expect(EditorPlaces.parseJump(bad) == nil, "\(bad)")
    }
  }

  @Test func aLinksPlace() {
    #expect(EditorPlaces.split(link: "src/a.rs:42") == ("src/a.rs", EditorPlace(line: 42)))
    #expect(
      EditorPlaces.split(link: "src/a.rs:42:17") == ("src/a.rs", EditorPlace(line: 42, column: 17)))
    #expect(EditorPlaces.split(link: "src/a.rs#L42") == ("src/a.rs", EditorPlace(line: 42)))
    #expect(
      EditorPlaces.split(link: "src/a.rs#L42-L50") == ("src/a.rs", EditorPlace(line: 42, endLine: 50)))
    #expect(
      EditorPlaces.split(link: "src/a.rs#L42-50") == ("src/a.rs", EditorPlace(line: 42, endLine: 50)))
    #expect(EditorPlaces.split(link: "src/a.rs") == ("src/a.rs", nil))
    #expect(EditorPlaces.split(link: "docs/a.md#usage") == ("docs/a.md", nil), "a heading's anchor")
    #expect(EditorPlaces.split(link: "a.rs#L9-L3").place == nil, "backwards")
    #expect(EditorPlaces.split(link: ":42").place == nil, "no path")
  }

  // MARK: - Landing

  private let text = "one\n\ttwo\r\nthree\rfour\n" as NSString

  @Test func linesCountEveryKindOfBreak() {
    #expect(EditorPlaces.lineStarts(text) == [0, 4, 10, 16, 21])
    #expect(EditorPlaces.lineNumber(text, at: 0) == 1)
    #expect(EditorPlaces.lineNumber(text, at: 5) == 2)
    #expect(EditorPlaces.lineNumber(text, at: 10) == 3)
    #expect(EditorPlaces.lineNumber(text, at: 16) == 4)
    #expect(EditorPlaces.lineNumber(text, at: 21) == 5)
  }

  @Test func aLineLandsAtItsStartAndFlashesIt() {
    let landing = EditorPlaces.landing(EditorPlace(line: 3), in: text)
    #expect(landing.select == NSRange(location: 10, length: 0))
    #expect(landing.flash == NSRange(location: 10, length: 5))
  }

  @Test func aColumnCountsTabsToTheirStop() {
    // Line 2 is "\ttwo": the tab fills columns 1–4, "t" is column 5.
    let at5 = EditorPlaces.landing(EditorPlace(line: 2, column: 5), in: text)
    #expect(at5.select == NSRange(location: 5, length: 0))
    let at3 = EditorPlaces.landing(EditorPlace(line: 2, column: 3), in: text)
    #expect(at3.select == NSRange(location: 4, length: 0), "inside the tab: before it")
    let past = EditorPlaces.landing(EditorPlace(line: 2, column: 99), in: text)
    #expect(past.select == NSRange(location: 8, length: 0), "past the end: the line's end")
  }

  @Test func aSpanSelectsItsLinesAndPastTheEndIsTheLast() {
    let span = EditorPlaces.landing(EditorPlace(line: 1, endLine: 2), in: text)
    #expect(span.select == NSRange(location: 0, length: 8))
    let beyond = EditorPlaces.landing(EditorPlace(line: 900), in: text)
    #expect(beyond.select == NSRange(location: 21, length: 0))
  }
}
