import Foundation
import Testing

@testable import EditorCore

/// The editor's keys worked out on the text alone (`EditorTextEdits`): indenting never
/// replaces a selection and keeps it on the same text, Tab to the next stop, Return keeping
/// the indent, smart ⌘←, and whole lines for cut, copy and paste.
struct EditorTextEditsTests {
  typealias E = EditorTextEdits

  /// `text` after `edit`, and the text the edit leaves selected.
  private func result(_ text: String, _ edit: E.Edit) -> (String, String) {
    let changed = (text as NSString).replacingCharacters(in: edit.range, with: edit.text)
    return (changed, (changed as NSString).substring(with: edit.selection))
  }

  @Test func indentingASelectionWithinOneLineNeverReplacesIt() {
    let text = "let abc = def\n"
    let edit = E.indent(text as NSString, NSRange(location: 4, length: 3))
    let (changed, selected) = result(text, edit)
    #expect(changed == "    let abc = def\n")
    #expect(selected == "abc", "the same text stays selected")
  }

  @Test func indentingWholeLinesKeepsThemWholeAndLeavesTheNextAlone() {
    let text = "a\nb\nc\n"
    // "a\nb\n": the selection reaches the start of "c" but takes none of it.
    let edit = E.indent(text as NSString, NSRange(location: 0, length: 4))
    let (changed, selected) = result(text, edit)
    #expect(changed == "    a\n    b\nc\n")
    #expect(selected == "    a\n    b\n")
  }

  @Test func indentingLeavesEmptyLinesEmpty() {
    let text = "a\n\nb"
    let (changed, selected) = result(text, E.indent(text as NSString, NSRange(location: 0, length: 4)))
    #expect(changed == "    a\n\n    b")
    #expect(selected == changed)
  }

  @Test func indentingWithACaretMovesItWithItsText() {
    let text = "abc\n"
    let edit = E.indent(text as NSString, NSRange(location: 1, length: 0))
    #expect(result(text, edit).0 == "    abc\n")
    #expect(edit.selection == NSRange(location: 5, length: 0))
  }

  @Test func outdentingGoesBackOneStop() {
    func outdent(_ text: String) -> String {
      result(text, E.outdent(text as NSString, NSRange(location: 0, length: 0))).0
    }
    #expect(outdent("        x") == "    x")
    #expect(outdent("      x") == "    x", "six spaces go back to the stop at four")
    #expect(outdent("  x") == "x")
    #expect(outdent("\tx") == "x")
    #expect(outdent("x") == "x")
  }

  @Test func outdentingKeepsTheSelectionOnItsText() {
    let text = "    abc\n    def\n"
    let edit = E.outdent(text as NSString, NSRange(location: 6, length: 8))
    let (changed, selected) = result(text, edit)
    #expect(changed == "abc\ndef\n")
    #expect(selected == "c\nde")
  }

  @Test func aCaretInRemovedIndentGoesToTheLineStart() {
    let text = "    abc"
    let edit = E.outdent(text as NSString, NSRange(location: 2, length: 0))
    #expect(edit.selection == NSRange(location: 0, length: 0))
  }

  @Test func tabWithNothingSelectedReachesTheNextStop() {
    #expect(E.tab("ab" as NSString, at: 2).text == "  ")
    #expect(E.tab("abcd" as NSString, at: 4).text == "    ")
    #expect(E.tab("\tx" as NSString, at: 2).text == "   ", "a tab counts to its stop")
    #expect(E.tab("ab" as NSString, at: 2).selection == NSRange(location: 4, length: 0))
    #expect(E.column("\tab" as NSString, at: 1) == 4)
  }

  @Test func returnKeepsTheIndent() {
    let text = "    foo"
    let (changed, _) = result(text, E.newline(text as NSString, NSRange(location: 7, length: 0)))
    #expect(changed == "    foo\n    ")
    let plain = "foo"
    #expect(result(plain, E.newline(plain as NSString, NSRange(location: 3, length: 0))).0 == "foo\n")
  }

  @Test func returnTrimsALineLeftHoldingOnlyItsIndent() {
    let blank = "    "
    let edit = E.newline(blank as NSString, NSRange(location: 4, length: 0))
    #expect(result(blank, edit).0 == "\n    ")
    // Return just inside the indent of a line: the line left behind is empty.
    let text = "    foo"
    let split = E.newline(text as NSString, NSRange(location: 4, length: 0))
    #expect(result(text, split).0 == "\n    foo")
    #expect(split.selection == NSRange(location: 5, length: 0), "before foo")
  }

  @Test func returnReplacesASelection() {
    let text = "  a bc"
    let edit = E.newline(text as NSString, NSRange(location: 3, length: 2))
    #expect(result(text, edit).0 == "  a\n  c")
  }

  @Test func smartLineStartGoesToTheTextThenColumnZero() {
    let text = "    foo\nbar" as NSString
    #expect(E.lineStart(text, from: 7) == 4)
    #expect(E.lineStart(text, from: 4) == 0)
    #expect(E.lineStart(text, from: 0) == 4)
    #expect(E.lineStart(text, from: 2) == 4)
    #expect(E.lineStart(text, from: 10) == 8, "a line with no indent: column 0")
    #expect(E.lineStart("   " as NSString, from: 3) == 0, "a blank line: column 0")
  }

  @Test func theWholeLineForCutAndCopy() {
    let text = "a\nb" as NSString
    #expect(E.wholeLine(text, at: 0).range == NSRange(location: 0, length: 2))
    #expect(E.wholeLine(text, at: 0).text == "a\n")
    #expect(E.wholeLine(text, at: 3).range == NSRange(location: 2, length: 1))
    #expect(E.wholeLine(text, at: 3).text == "b\n", "the last line copies as a line")
  }

  @Test func aWholeLinePastesAboveTheCaretsLine() {
    let text = "a\nbc\n"
    let edit = E.pasteLineAbove(text as NSString, line: "x\n", at: 3)
    #expect(result(text, edit).0 == "a\nx\nbc\n")
    #expect(edit.selection == NSRange(location: 5, length: 0), "still after the b")
  }

  @Test func utf16OffsetsHoldAcrossEmoji() {
    let text = "    🙂 a\n"
    let edit = E.indent(text as NSString, NSRange(location: 4, length: 2))
    let (changed, selected) = result(text, edit)
    #expect(changed == "        🙂 a\n")
    #expect(selected == "🙂")
  }
}
