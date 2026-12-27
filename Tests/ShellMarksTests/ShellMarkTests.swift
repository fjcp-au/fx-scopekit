import Foundation
import Testing

@testable import ShellMarks

/// The kind mark's parser, the margin's table and the dimming decision: no terminal.
struct ShellMarkTests {
  private static func parse(_ payload: String) -> ShellMark? {
    ShellMark.parse(ArraySlice(Array(payload.utf8)))
  }

  private static func wire(_ payload: String) -> ShellMark.Wire? {
    ShellMark.parseWire(ArraySlice(Array(payload.utf8)))
  }

  @Test func parsesEachKind() {
    #expect(Self.parse("kind=prompt") == ShellMark(kind: .prompt, origin: nil))
    #expect(Self.parse("kind=stdout") == ShellMark(kind: .stdout, origin: nil))
    #expect(Self.parse("kind=stderr") == ShellMark(kind: .stderr, origin: nil))
    #expect(
      Self.parse("kind=command;origin=agent") == ShellMark(kind: .command, origin: .agent))
    #expect(
      Self.parse("kind=command;origin=human-shared")
        == ShellMark(kind: .command, origin: .humanShared))
  }

  @Test func ignoresWhatItDoesNotKnow() {
    #expect(Self.parse("kind=sparkle") == nil)
    #expect(Self.parse("origin=agent") == nil)
    #expect(Self.parse("") == nil)
    #expect(Self.parse("kind=stdout;colour=blue;origin=robot")?.kind == .stdout)
    #expect(Self.parse("future=1;kind=stderr")?.kind == .stderr)
    // An origin means something only on a command.
    #expect(Self.parse("kind=stdout;origin=agent")?.origin == nil)
  }

  @Test func marginItemsFollowTheTable() {
    #expect(ShellMark(kind: .command, origin: .agent).marginItem == .symbol("sparkles"))
    #expect(ShellMark(kind: .command, origin: .human).marginItem == .glyph("$"))
    #expect(ShellMark(kind: .command, origin: .humanShared).marginItem == .glyph("$"))
    #expect(ShellMark(kind: .prompt, origin: nil).marginItem == .glyph("›"))
    #expect(ShellMark(kind: .stdout, origin: nil).marginItem == nil)
    #expect(
      ShellMark(kind: .stderr, origin: nil).marginItem == .symbol("exclamationmark.triangle"))
    #expect(MarginItem.wrap == .symbol("arrow.turn.down.right"))
  }

  @Test func strongestKindWinsARow() {
    let command = ShellMark(kind: .command, origin: .agent)
    let stderr = ShellMark(kind: .stderr, origin: nil)
    let stdout = ShellMark(kind: .stdout, origin: nil)
    let prompt = ShellMark(kind: .prompt, origin: nil)
    #expect(prompt.strongest(with: stdout) == stdout)
    #expect(stdout.strongest(with: stderr) == stderr)
    #expect(stderr.strongest(with: command) == command)
    #expect(command.strongest(with: stdout) == command)
  }

  @Test func parsesTheFilterAndSentMarks() {
    #expect(Self.wire("sent") == .sent)
    #expect(
      Self.wire("kind=command;origin=agent;filter=1")
        == .mark(ShellMark(kind: .command, origin: .agent), filter: true))
    #expect(
      Self.wire("kind=command;origin=agent")
        == .mark(ShellMark(kind: .command, origin: .agent), filter: false))
    #expect(Self.wire("kind=stdout") == .mark(ShellMark(kind: .stdout), filter: false))
    #expect(Self.wire("nonsense") == nil)
  }

  @Test func aFilteredLineIsDimmedUnlessSent() {
    #expect(ShellMark.dims([]) == false)
    #expect(ShellMark.dims([ShellMark(kind: .stdout)]) == false)
    #expect(ShellMark.dims([ShellMark(kind: .stdout, filtered: true)]) == true)
    #expect(ShellMark.dims([ShellMark(kind: .stdout, filtered: true, sent: true)]) == false)
    // A wrapped line: the sent mark is on its last row only.
    #expect(
      ShellMark.dims([
        ShellMark(kind: .stdout, filtered: true),
        ShellMark(kind: .stdout, filtered: true, sent: true),
      ]) == false)
  }
}
