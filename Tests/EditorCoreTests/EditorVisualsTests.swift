import Foundation
import Testing

@testable import EditorCore

/// The visualisation (v1.97.0): what `EditorVisuals` finds in a text (tabs, line endings
/// and invisible characters); what a text view does with it is each app's to test.
@MainActor
struct EditorVisualsTests {
  // MARK: - Line endings

  @Test func lfIsSaidNothingOf() {
    let endings = EditorVisuals.endings("a\nb\nc" as NSString)
    #expect(endings == EditorEndings(lf: 2, crlf: 0, cr: 0))
    #expect(endings.note == nil)
    #expect(endings.marked.isEmpty)
    #expect(EditorVisuals.endings("no breaks" as NSString).note == nil)
    #expect(EditorVisuals.endings("" as NSString).note == nil)
  }

  @Test func crlfAndCRAreNoted() {
    let crlf = EditorVisuals.endings("a\r\nb\r\n" as NSString)
    #expect(crlf == EditorEndings(lf: 0, crlf: 2, cr: 0))
    #expect(crlf.note == "CRLF")
    #expect(crlf.marked.isEmpty, "one kind: the header says it once")
    let cr = EditorVisuals.endings("a\rb\r" as NSString)
    #expect(cr == EditorEndings(lf: 0, crlf: 0, cr: 2))
    #expect(cr.note == "CR")
  }

  @Test func aMixedFileMarksTheOddOnesOut() {
    let mostlyLF = EditorVisuals.endings("a\nb\nc\r\nd\re" as NSString)
    #expect(mostlyLF == EditorEndings(lf: 2, crlf: 1, cr: 1))
    #expect(mostlyLF.isMixed)
    #expect(mostlyLF.commonest == .lf)
    #expect(mostlyLF.marked == [.crlf, .cr])
    #expect(mostlyLF.note?.hasPrefix("Mixed LF/") == true)
    let mostlyCRLF = EditorVisuals.endings("a\r\nb\r\nc\n" as NSString)
    #expect(mostlyCRLF.commonest == .crlf)
    #expect(mostlyCRLF.marked == [.lf])
    #expect(mostlyCRLF.note == "Mixed CRLF/LF")
    #expect(EditorVisuals.endings("a\r\nb\n" as NSString).commonest == .lf, "LF wins a tie")
  }

  @Test func aCRAcrossTheBufferStillPairs() {
    // The scan reads in blocks: a CR ending one and an LF starting the next is a CRLF.
    let text = String(repeating: "x", count: 4095) + "\r\n" + "y\r\n"
    #expect(EditorVisuals.endings(text as NSString) == EditorEndings(lf: 0, crlf: 2, cr: 0))
  }

  // MARK: - Marks

  @Test func tabsAndOddEndingsAreMarked() {
    let text = "\tone\r\ntwo\n\t\tthree\r" as NSString
    let marks = EditorVisuals.marks(
      text, in: NSRange(location: 0, length: text.length), endings: [.crlf, .cr])
    #expect(
      marks == [
        .tab(NSRange(location: 0, length: 1)),
        .ending(NSRange(location: 4, length: 2), .crlf),
        .tab(NSRange(location: 10, length: 1)),
        .tab(NSRange(location: 11, length: 1)),
        .ending(NSRange(location: 17, length: 1), .cr),
      ])
    let lfMarked = EditorVisuals.marks(
      text, in: NSRange(location: 0, length: text.length), endings: [.lf])
    #expect(lfMarked.contains(.ending(NSRange(location: 9, length: 1), .lf)))
    #expect(!lfMarked.contains { if case .ending(_, .crlf) = $0 { true } else { false } })
  }

  @Test func aCRLFSplitByTheRangeIsStillOne() {
    let text = "a\r\nb" as NSString
    #expect(
      EditorVisuals.marks(text, in: NSRange(location: 0, length: 2), endings: [.cr]).isEmpty,
      "the CR's LF lies past the range: a CRLF, not a CR")
    #expect(
      EditorVisuals.marks(text, in: NSRange(location: 2, length: 2), endings: [.lf]).isEmpty,
      "the LF's CR lies before the range")
  }

  @Test func oddInvisiblesAreMarkedAndNamed() {
    let text = "\u{FEFF}a\u{200B}b\u{202E}c\u{FEFF}d\u{200F}e\u{2066}f" as NSString
    let marks = EditorVisuals.marks(text, in: NSRange(location: 0, length: text.length), endings: [])
    let names = marks.compactMap { mark -> String? in
      if case .invisible(_, let invisible) = mark { invisible.short } else { nil }
    }
    #expect(names == ["ZWSP", "RLO", "BOM", "RLM", "LRI"], "a BOM at the very start is a BOM, not odd")
    #expect(EditorInvisible.named(0x200B, at: 3)?.help == "U+200B ZERO WIDTH SPACE")
    #expect(EditorInvisible.named(0x0041, at: 3) == nil)
    #expect(EditorInvisible.named(0x00A0, at: 3) == nil, "a no-break space draws a space")
  }
}
