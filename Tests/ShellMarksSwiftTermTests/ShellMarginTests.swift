import Foundation
import ShellMarks
import ShellMarksSwiftTerm
import SwiftTerm
import Testing

/// The shell margin's brain (v1.108.0): the kind mark's parser, the row tagging, and
/// what the margin shows beside a row. No view is drawn, so these run in the sandbox.
struct ShellMarginTests {
  private final class Delegate: TerminalDelegate {
    func send(source: Terminal, data: ArraySlice<UInt8>) {}
  }

  private struct Rig {
    let delegate = Delegate()
    let terminal: Terminal
    let kinds: ShellRowKinds

    init(cols: Int = 20, rows: Int = 5, scrollback: Int = 100) {
      var options = TerminalOptions.default
      options.cols = cols
      options.rows = rows
      options.scrollback = scrollback
      terminal = Terminal(delegate: delegate, options: options)
      kinds = ShellRowKinds.attach(to: terminal)
    }

    /// Feeds what a shell writes, then lets the tagger see the cursor move.
    func feed(_ text: String) {
      terminal.feed(text: text)
      kinds.sync()
    }

    /// What the screen's rows show, "" where the margin is blank: a glyph as itself, the
    /// `sparkles` symbol as `✨`, the warning triangle as `!`, the wrap symbol as `↳`.
    func margin() -> [String] {
      (0..<terminal.rows).map { row in
        switch kinds.item(visibleRow: row) {
        case .glyph(let text): return text
        case .symbol("sparkles"): return "✨"
        case .symbol("exclamationmark.triangle"): return "!"
        case .symbol("arrow.turn.down.right"): return "↳"
        case .symbol(let name): return "?\(name)"
        case nil: return ""
        }
      }
    }
  }

  private static func mark(_ kind: String, origin: String? = nil) -> String {
    "\u{1B}]7717;kind=\(kind)\(origin.map { ";origin=\($0)" } ?? "")\u{07}"
  }

  // MARK: Tagging

  @Test func marksTagTheRowsTheyArriveOn() {
    let rig = Rig(rows: 8)
    rig.feed(Self.mark("prompt") + "$ \r\n" + Self.mark("command", origin: "agent") + "ls\r\n")
    rig.feed(Self.mark("stdout") + "a\r\nb\r\n" + Self.mark("stderr") + "oops\r\n")
    #expect(rig.margin() == ["›", "✨", "", "", "!", "", "", ""])
  }

  @Test func aMarkHoldsUntilTheNextOne() {
    let rig = Rig(rows: 8)
    rig.feed(Self.mark("stderr") + "one\r\n")
    rig.feed("two\r\nthree\r\n")  // later chunks, no mark
    #expect(rig.margin().prefix(3) == ["!", "!", "!"])
  }

  @Test func aCommandKeepsItsRowWhenOutputFollowsOnIt() {
    let rig = Rig()
    rig.feed(Self.mark("command", origin: "human") + "ls" + Self.mark("stdout") + "x\r\n")
    #expect(rig.margin().first == "$")
  }

  @Test func wrappedRowsShowTheWrapSymbolAndBlankRowsNothing() {
    let rig = Rig(cols: 10, rows: 8)
    rig.feed(Self.mark("stderr") + String(repeating: "x", count: 25) + "\r\n\r\ntail\r\n")
    // Three rows of one line, a blank row, then a row of the same output.
    #expect(rig.margin().prefix(5) == ["!", "↳", "↳", "", "!"])
  }

  @Test func outputRowsHaveNoMarkButTheirWrapsDo() {
    let rig = Rig(cols: 10, rows: 8)
    rig.feed(Self.mark("stdout") + String(repeating: "x", count: 15) + "\r\nshort\r\n")
    #expect(rig.margin().prefix(3) == ["", "↳", ""])
  }

  @Test func rowsWithNoMarkAreBlank() {
    let rig = Rig()
    rig.feed("untagged\r\n" + Self.mark("stdout") + "tagged\r\n")
    #expect(rig.margin().prefix(2) == ["", ""])
    rig.feed(Self.mark("stderr") + "bad\r\n")
    #expect(rig.margin().prefix(3) == ["", "", "!"])
  }

  @Test func tagsFollowTheirRowsAsScrollbackTrims() {
    let rig = Rig(rows: 3, scrollback: 4)
    for n in 0..<30 {
      rig.feed(Self.mark(n % 2 == 0 ? "stdout" : "stderr") + "line \(n)\r\n")
    }
    let top = rig.terminal.buffer.totalLinesTrimmed
    #expect(top > 0)
    #expect(rig.kinds.tags.keys.allSatisfy { $0 >= top })
    // The screen's rows are the last lines written, and keep their own kinds.
    rig.feed(Self.mark("command", origin: "agent") + "last\r\n")
    #expect(rig.margin().suffix(2).first == "✨")
    let first = rig.terminal.buffer.totalLinesTrimmed
    for n in 0..<3 {
      let text = rig.terminal.getScrollInvariantLine(row: first + n)?.translateToString(trimRight: true)
      let number = Int(text?.dropFirst(5) ?? "") ?? -1
      #expect(rig.kinds.tags[first + n]?.kind == (number % 2 == 0 ? .stdout : .stderr))
    }
  }

  /// The apps' scrollback size (fx-macroscope's `Scrollback.lines`).
  private static let realScrollback = 10_000

  @Test func tagsPruneAtTheRealScrollbackSize() {
    let rig = Rig(rows: 5, scrollback: Self.realScrollback)
    let total = Self.realScrollback + 500
    for n in 0..<total {
      rig.feed(Self.mark(n % 2 == 0 ? "stdout" : "stderr") + "l\(n)\r\n")
    }
    let top = rig.terminal.buffer.totalLinesTrimmed
    #expect(top > 0)
    #expect(rig.kinds.tags.keys.allSatisfy { $0 >= top })
    #expect(rig.kinds.tags.count <= Self.realScrollback + rig.terminal.rows)
  }

  @Test func theAlternateScreenHidesTheMarginAndTagsNothing() {
    let rig = Rig()
    rig.feed(Self.mark("stderr") + "before\r\n")
    let before = rig.kinds.tags
    rig.feed("\u{1B}[?1049h" + Self.mark("stderr") + "full screen\r\nmore\r\n")
    #expect(rig.margin() == Array(repeating: "", count: 5))
    #expect(rig.kinds.tags == before)
    rig.feed("\u{1B}[?1049l")
    #expect(rig.margin().first == "!")
    // What follows, back on the normal screen, is still the output's.
    rig.feed("after\r\n")
    #expect(rig.margin().prefix(2) == ["!", "!"])
  }

  @Test func aResetForgetsTheTags() {
    // A reset is seen by the scrollback's numbering starting again, so trim some first.
    let rig = Rig(rows: 3, scrollback: 4)
    for _ in 0..<20 { rig.feed(Self.mark("stdout") + "a\r\n") }
    #expect(rig.terminal.buffer.totalLinesTrimmed > 0)
    rig.feed("\u{1B}c")
    #expect(rig.kinds.tags.isEmpty)
    rig.feed("plain\r\n")
    #expect(rig.margin() == Array(repeating: "", count: 3))
  }

  @Test func aNarrowerTerminalReflowsTagsWithTheirLines() {
    let rig = Rig(cols: 20, rows: 6)
    rig.feed(Self.mark("command", origin: "agent") + "echo\r\n")
    rig.feed(Self.mark("stdout") + "abcdefghijklmnop\r\n")
    rig.feed(Self.mark("stderr") + "boom\r\n")
    rig.kinds.willResize()
    rig.terminal.resize(cols: 8, rows: 6)
    rig.kinds.didResize()
    // The 16 characters now take two rows: no mark for the output, the wrap symbol on
    // the second.
    let glyphs = rig.margin().filter { !$0.isEmpty }
    #expect(glyphs == ["✨", "↳", "!"])
  }
}
