import Testing

@testable import MicroProtocol

/// `Workdir`, the port of `microprotocol::workdir`: the same answers as its Rust tests.
struct WorkdirTests {
  @Test(arguments: [
    ("docs", "docs"), ("docs/", "docs"), ("./docs/./fixtures", "docs/fixtures"),
    ("docs/../crates", "crates"), ("", "."), (".", "."), ("docs/..", "."),
  ])
  func aRelativePathNormalises(raw: String, form: String) {
    #expect(Workdir.normalise(raw) == form)
  }

  @Test(arguments: ["/etc", "..", "docs/../..", "a\0b"])
  func anAbsoluteOrClimbingPathHasNoForm(raw: String) {
    #expect(Workdir.normalise(raw) == nil)
  }

  @Test func relativeComparesWholeComponents() {
    #expect(Workdir.relative(root: "/w/ms", dir: "/w/ms") == ".")
    #expect(Workdir.relative(root: "/w/ms", dir: "/w/ms/docs/x") == "docs/x")
    #expect(Workdir.relative(root: "/w/ms/", dir: "/w/ms/docs") == "docs")
    #expect(Workdir.relative(root: "/w/ms", dir: "/w/msx") == nil, "a sibling sharing a prefix")
    #expect(Workdir.relative(root: "/w/ms", dir: "/w") == nil)
    #expect(Workdir.relative(root: "/private/var/ms", dir: "/var/ms") == nil, "lexical")
  }

  @Test func resolveAndShown() {
    #expect(Workdir.resolve(root: "/w/ms", "docs") == "/w/ms/docs")
    #expect(Workdir.resolve(root: "/w/ms", ".") == "/w/ms")
    #expect(Workdir.resolve(root: "/w/ms", "/etc") == "/w/ms", "not in the form: the root")
    #expect(Workdir.shown(".") == "$/")
    #expect(Workdir.shown("docs/fixtures") == "$/docs/fixtures/")
  }

  @Test func theTurnLineIsDropped() {
    #expect(Workdir.withoutTurnLine("fix it\n\n[cwd: $/docs/]") == "fix it")
    #expect(Workdir.withoutTurnLine("fix it\n\n[cwd: $/]") == "fix it")
    #expect(Workdir.withoutTurnLine("two\n\nparagraphs\n\n[cwd: $/]") == "two\n\nparagraphs")
    #expect(Workdir.withoutTurnLine("no line here") == "no line here")
    #expect(Workdir.withoutTurnLine("[cwd: $/] at the start") == "[cwd: $/] at the start")
    #expect(Workdir.withoutTurnLine("x\n\n[cwd: $/]\nmore]") == "x\n\n[cwd: $/]\nmore]", "not last")
    // A session's first message carries the session line above the turn line.
    #expect(
      Workdir.withoutTurnLine("what did it print?\n\n[session: fx-microharness v1.68.0]\n[cwd: $/]")
        == "what did it print?")
    #expect(Workdir.withoutTurnLine("one\n[cwd: $/]") == "one\n[cwd: $/]", "no blank line, no session")
    #expect(
      Workdir.withoutTurnLine("a\n\n[note: x]\n[cwd: $/]") == "a\n\n[note: x]\n[cwd: $/]",
      "only a session line makes it a turn line")
  }

  @Test func theTimeLineGoesWithTheTurnLine() {
    let now = "[now: 2026-11-18 23:41:07+11:00 (Wed)]"
    #expect(Workdir.withoutTurnLine("fix it\n\n\(now)\n[cwd: $/]") == "fix it")
    #expect(Workdir.withoutTurnLine("fix it\n\n\(now)\n[cwd: $/docs/]") == "fix it")
    #expect(Workdir.withoutTurnLine("a\n\n[file: $/a.md]\n\(now)\n[cwd: $/]") == "a")
    #expect(Workdir.withoutTurnLine("hi\n\n[session: fx-microharness 2.3.1]\n\(now)\n[cwd: $/]") == "hi")
    #expect(
      Workdir.withoutTurnLine("hi\n\n[session: fx-microharness 2.3.1]\n[file: $/a.md]\n\(now)\n[cwd: $/]")
        == "hi")
    // an old message, without it
    #expect(Workdir.withoutTurnLine("fix it\n\n[cwd: $/]") == "fix it")
    // not the harness's lines: as it came
    let noBlank = "one\n\(now)\n[cwd: $/]"
    #expect(Workdir.withoutTurnLine(noBlank) == noBlank, "no blank line, no session")
    let noTurn = "a\n\n\(now)"
    #expect(Workdir.withoutTurnLine(noTurn) == noTurn)
    // a [now: written by the human mid-text stays
    let typed = "what does [now: x] mean?\n\n[cwd: $/]"
    #expect(Workdir.withoutTurnLine(typed) == "what does [now: x] mean?")
    let typedLine = "see\n[now: x]\nmore\n\n\(now)\n[cwd: $/]"
    #expect(Workdir.withoutTurnLine(typedLine) == "see\n[now: x]\nmore")
    let typedLast = "see\n\n[now: x]"
    #expect(Workdir.withoutTurnLine(typedLast) == typedLast)
  }

  @Test func theFileLineGoesWithTheTurnLine() {
    #expect(
      Workdir.withoutTurnLine("summarise\n\n[file: $/docs/notes.md]\n[cwd: $/]") == "summarise")
    #expect(Workdir.withoutTurnLine("again\n\n[file: $/n.md]\n[cwd: $/docs/]") == "again")
    #expect(
      Workdir.withoutTurnLine("hi\n\n[session: fx-microharness 2.1.1]\n[file: $/n.md]\n[cwd: $/]")
        == "hi")
    let noBlank = "one\n[file: $/n.md]\n[cwd: $/]"
    #expect(Workdir.withoutTurnLine(noBlank) == noBlank, "no blank line, no session")
    let noTurn = "a\n\n[file: $/n.md]"
    #expect(Workdir.withoutTurnLine(noTurn) == noTurn)
    let fileFirst = "a\n\n[note: x]\n[file: $/n.md]\n[cwd: $/]"
    #expect(Workdir.withoutTurnLine(fileFirst) == fileFirst, "only a session line or a blank")
  }
}
