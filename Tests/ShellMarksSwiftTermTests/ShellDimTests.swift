import Foundation
import ShellMarks
import ShellMarksSwiftTerm
import SwiftTerm
import Testing

/// Dimming the rows of a filtered command the model wasn't sent: the wire's
/// `filter=1` and `sent` marks, and which rows the tagger says are dimmed. No view is
/// drawn, so these run in the sandbox.
struct ShellDimTests {
  private final class Delegate: TerminalDelegate {
    func send(source: Terminal, data: ArraySlice<UInt8>) {}
  }

  private struct Rig {
    let delegate = Delegate()
    let terminal: Terminal
    let kinds: ShellRowKinds

    init(cols: Int = 20, rows: Int = 8) {
      var options = TerminalOptions.default
      options.cols = cols
      options.rows = rows
      options.scrollback = 100
      terminal = Terminal(delegate: delegate, options: options)
      kinds = ShellRowKinds.attach(to: terminal)
    }

    func feed(_ text: String) {
      terminal.feed(text: text)
      kinds.sync()
    }

    /// `D` for each screen row that is dimmed, `.` for the others.
    func dimmed() -> String {
      String((0..<terminal.rows).map { kinds.isDimmed(visibleRow: $0) ? "D" : "." })
    }
  }

  private static func mark(_ fields: String) -> String { "\u{1B}]7717;\(fields)\u{07}" }
  private static let sent = mark("sent")
  private static func command(filter: Bool) -> String {
    mark("kind=command;origin=agent" + (filter ? ";filter=1" : ""))
  }

  // MARK: The tagger

  @Test func inAFilteredCommandOnlyTheSentRowsStayBright() {
    let rig = Rig()
    rig.feed(Self.mark("kind=prompt") + "$ ")
    rig.feed(Self.command(filter: true) + "grep x\r\n")
    rig.feed(Self.mark("kind=stdout") + "one\r\n")
    rig.feed("two" + Self.sent + "\r\n")
    rig.feed("three\r\n")
    rig.feed(Self.mark("kind=prompt") + "$ ")
    // Rows: prompt and command (one row, never dimmed), one, two (sent), three, prompt.
    #expect(rig.dimmed() == ".D.D....")
  }

  @Test func anUnfilteredCommandIsNeverDimmed() {
    let rig = Rig()
    rig.feed(Self.mark("kind=prompt") + "$ ")
    rig.feed(Self.command(filter: false) + "ls\r\n")
    rig.feed(Self.mark("kind=stdout") + "one\r\ntwo\r\n")
    rig.feed(Self.mark("kind=prompt") + "$ ")
    #expect(rig.dimmed() == "........")
  }

  @Test func aFilteredCommandWithoutSentMarksDimsAllItsRows() {
    let rig = Rig()
    rig.feed(Self.mark("kind=prompt") + "$ ")
    rig.feed(Self.command(filter: true) + "grep zzz\r\n")
    rig.feed(Self.mark("kind=stdout") + "one\r\n")
    rig.feed(Self.mark("kind=prompt") + "$ ")
    #expect(rig.dimmed() == ".D......")
  }

  @Test func theCommandRowIsNeverDimmed() {
    let rig = Rig()
    rig.feed(Self.mark("kind=prompt") + "$ ")
    rig.feed(Self.command(filter: true) + "grep zzz\r\n")
    // Nothing printed yet, and nothing sent: the command's row stays bright.
    #expect(rig.dimmed() == "........")
    rig.feed(Self.mark("kind=stdout") + "one\r\n")
    #expect(rig.dimmed() == ".D......")
  }

  @Test func theNextCommandIsBrightAgain() {
    let rig = Rig()
    rig.feed(Self.mark("kind=prompt") + "$ ")
    rig.feed(Self.command(filter: true) + "grep zzz\r\n")
    rig.feed(Self.mark("kind=stdout") + "one\r\n")
    rig.feed(Self.mark("kind=prompt") + "$ ")
    rig.feed(Self.command(filter: false) + "ls\r\n")
    rig.feed(Self.mark("kind=stdout") + "a\r\n")
    // Rows: prompt and command (filtered), one, prompt and command, a.
    #expect(rig.dimmed() == ".D......")
  }

  @Test func aSentMarkBeforeAnyKindMarkIsNothing() {
    let rig = Rig()
    rig.feed("plain" + Self.sent + "\r\nmore\r\n")
    #expect(rig.dimmed() == "........")
  }

  @Test func aWrappedSentLineIsBrightOnAllItsRows() {
    let rig = Rig(cols: 10)
    rig.feed(Self.mark("kind=prompt") + "$ ")
    rig.feed(Self.command(filter: true) + "grep\r\n")
    rig.feed(Self.mark("kind=stdout") + String(repeating: "x", count: 15) + Self.sent + "\r\n")
    rig.feed(Self.mark("kind=prompt") + "$ ")
    // Rows: prompt and command, the 15 x's over two rows (both bright), prompt.
    #expect(rig.dimmed() == "........")
  }
}
