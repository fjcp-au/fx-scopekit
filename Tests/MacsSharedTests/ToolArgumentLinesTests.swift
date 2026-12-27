import MacsShared
import MacsSharedCore
import Testing

/// A tool call's full arguments for its row's expander, the Mac's and the phone's.
struct ToolArgumentLinesTests {
  private func lines(
    _ tool: String, headline: String = "", _ arguments: [String: ToolArgumentValue]?
  ) -> [String]? {
    ToolArgumentLines.lines(tool: tool, headline: headline, arguments: arguments)
  }

  @Test func noArgumentsLeaveTheRowAsItWas() {
    #expect(lines("READ FILE", headline: "a.txt", nil) == nil)
    #expect(lines("READ FILE", headline: "a.txt", [:]) == nil)
  }

  @Test func theHeadlineArgumentIsNotRepeated() {
    #expect(lines("READ FILE", headline: "a.txt", ["path": .string("a.txt")]) == nil)
    #expect(
      lines("READ FILE", headline: "a.txt", ["path": .string("a.txt"), "offset": .number(10), "limit": .number(5)])
        == ["limit: 5", "offset: 10"])
  }

  @Test func theRunnersKeepTheirTunedExpand() {
    #expect(lines("RUN SHELL", headline: "date", ["command": .string("date"), "timeout": .number(5)]) == nil)
    #expect(lines("RUN SAFE SCRIPT", headline: "git-commit", ["name": .string("git-commit")]) == nil)
  }

  @Test func anEditIsAnOldNewDiffBelowTheOtherArguments() {
    let edit: [String: ToolArgumentValue] = [
      "path": .string("src/main.rs"), "old_string": .string("fn old() {\n}"),
      "new_string": .string("fn new() {}"), "expected_sha": .string("3f2a9c1b7d4e"),
    ]
    #expect(
      lines("EDIT FILE", headline: "src/main.rs", edit) == [
        "expected_sha: 3f2a9c1b7d4e", "- fn old() {", "- }", "+ fn new() {}",
      ])
  }

  @Test func aBatchOfEditsIsNumbered() {
    let edits: [String: ToolArgumentValue] = [
      "path": .string("a"),
      "edits": .array([
        .object(["old_string": .string("x"), "new_string": .string("y")]),
        .object(["old_string": .string("p"), "new_string": .string("q")]),
      ]),
    ]
    #expect(
      lines("EDIT FILE", headline: "a", edits) == [
        "edit 1 of 2:", "- x", "+ y", "edit 2 of 2:", "- p", "+ q",
      ])
  }

  @Test func aMalformedEditListIsPlainYAML() {
    let edits: [String: ToolArgumentValue] = ["edits": .array([.string("x")])]
    #expect(lines("EDIT FILE", edits) == ["edits:", "  - x"])
  }

  @Test func multiLineStringsAreBlocksAndLongOnesAreCapped() throws {
    let content = (1...45).map { "line \($0)" }.joined(separator: "\n") + "\n"
    let shown = try #require(lines("WRITE FILE", headline: "f", ["path": .string("f"), "content": .string(content)]))
    #expect(shown.first == "content: |")
    #expect(shown[1] == "  line 1")
    #expect(shown.count == 1 + ToolArgumentLines.maxValueLines + 1)
    #expect(shown.last == "  … 5 more lines")
  }

  @Test func scalarsAndStructuresReadAsTheReplayWordsThem() {
    #expect(
      lines("FETCH URL", headline: "u", [
        "url": .string("u"), "raw": .bool(true), "ratio": .number(1.5), "none": .null,
        "headers": .object(["b": .string("2"), "a": .string("1")]),
      ]) == ["headers:", "  a: 1", "  b: 2", "none: null", "ratio: 1.5", "raw: true"])
  }
  @Test func anUnsandboxedTwinsEditIsADiffToo() {
    let edit: [String: ToolArgumentValue] = [
      "path": .string("a"), "old_string": .string("x"), "new_string": .string("y"),
    ]
    #expect(lines("EDIT FILE UNSANDBOXED", headline: "a", edit) == ["- x", "+ y"])
    #expect(lines("edit-file-unsandboxed", headline: "a", edit) == ["- x", "+ y"])
  }

  @Test func eachLineSaysWhatItIsForItsColour() throws {
    let edits: [String: ToolArgumentValue] = [
      "path": .string("a"), "expected_sha": .string("abc"),
      "edits": .array([
        .object(["old_string": .string("x"), "new_string": .string("y")]),
        .object([
          "old_string": .string((1...41).map(String.init).joined(separator: "\n")),
          "new_string": .string("q"),
        ]),
      ]),
    ]
    let styled = try #require(
      ToolArgumentLines.styledLines(tool: "edit-file", headline: "a", arguments: edits))
    #expect(styled.first == .init("expected_sha: abc", .plain))
    #expect(styled[1] == .init("edit 1 of 2:", .heading))
    #expect(styled[2] == .init("- x", .removed))
    #expect(styled[3] == .init("+ y", .added))
    #expect(styled.contains(.init("- … 1 more line", .more)))
    #expect(styled.last == .init("+ q", .added))
    #expect(styled.map(\.text) == ToolArgumentLines.lines(tool: "edit-file", headline: "a", arguments: edits))
  }
}
