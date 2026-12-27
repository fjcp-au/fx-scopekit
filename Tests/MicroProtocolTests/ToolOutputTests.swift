import Foundation
import MicroProtocol
import Testing

/// A running call's output (fx-microprotocol 1.81.0's `tool-output`, `docs/tool-output.md`):
/// the wire, the bounded tail, and the transcript keeping it on the call's row until
/// its result.
@MainActor
struct ToolOutputTests {
  // MARK: The wire

  @Test func theSpecsLinesDecode() {
    #expect(
      MicaMessage(
        line: #"{"type":"tool-banner","name":"RUN SHELL","args":"cargo test","attention":"plain","tool":"run-shell","arguments":{"command":"cargo test"},"call":"c17"}"#)
        == .toolBanner(
          name: "RUN SHELL", args: "cargo test", attention: .plain, tool: "run-shell",
          arguments: ["command": .string("cargo test")], call: "c17"))
    #expect(
      MicaMessage(line: #"{"type":"tool-output","call":"c17","stream":"stdout","text":"   Compiling foo v0.1.0\n"}"#)
        == .toolOutput(call: "c17", stream: .stdout, text: "   Compiling foo v0.1.0\n"))
    #expect(
      MicaMessage(
        line: #"{"type":"tool-output","call":"c17","stream":"stderr","text":"warning: unused import\n","dropped":20480}"#)
        == .toolOutput(call: "c17", stream: .stderr, text: "warning: unused import\n", dropped: 20480))
    #expect(
      MicaMessage(line: #"{"type":"tool-output","call":"c17","stream":"stdout","text":"a\rb","tail":true}"#)
        == .toolOutput(call: "c17", stream: .stdout, text: "a\rb", tail: true))
    #expect(
      MicaMessage(line: #"{"type":"tool-result","tool":"run-shell","ok":true,"summary":"exit code 0","call":"c17"}"#)
        == .toolResult(tool: "run-shell", ok: true, summary: "exit code 0", call: "c17"))
  }

  @Test func theWireIsReadLeniently() {
    #expect(
      MicaMessage(line: #"{"type":"tool-banner","name":"X","args":"","attention":"plain","call":""}"#)
        == .toolBanner(name: "X", args: "", attention: .plain), "an empty call is none")
    #expect(
      MicaMessage(line: #"{"type":"tool-result","tool":"t","ok":true,"summary":""}"#)
        == .toolResult(tool: "t", ok: true, summary: ""), "no call: an older harness")
    #expect(
      MicaMessage(line: #"{"type":"tool-output","call":"c","stream":"other","text":"x"}"#)
        == .toolOutput(call: "c", stream: .stdout, text: "x"), "an unknown stream is stdout")
    #expect(
      MicaMessage(line: #"{"type":"tool-output","stream":"stdout","text":"x"}"#)
        == .unknown(type: "tool-output"), "no call: skipped")
    #expect(
      MicaMessage(line: #"{"type":"tool-output","call":"c","stream":"stdout"}"#)
        == .unknown(type: "tool-output"), "no text: skipped")
  }

  // MARK: The tail

  private func texts(_ tail: ToolOutputTail) -> [String] { tail.shownLines.map(\.text) }

  @Test func linesSplitAndAReturnRedrawsInPlace() {
    var tail = ToolOutputTail("test a ... ok\ntest b ... ok\rtest c ... ")
    #expect(texts(tail) == ["test a ... ok", "test c ... ok"], "overwritten as a terminal does")
    tail.append("FAIL\n", stream: .stdout)
    #expect(texts(tail) == ["test a ... ok", "test c ... FAIL"])
    tail.append(" 10%\r 50%\r100%\r\n", stream: .stdout)
    #expect(texts(tail).last == "100%", "a progress bar, and CRLF ends the line")
    tail.append("a\r", stream: .stdout)
    tail.append("\nb", stream: .stdout)
    #expect(texts(tail).suffix(2) == ["a", "b"], "a return then a newline, across events")
  }

  @Test func eachStreamKeepsItsLines() {
    var tail = ToolOutputTail("building", stream: .stdout)
    tail.append("warning: x\n", stream: .stderr)
    tail.append(" done\n", stream: .stdout)
    #expect(
      tail.shownLines
        == [.init("building"), .init("warning: x", .stderr), .init(" done")])
  }

  @Test func theTailIsBounded() {
    var tail = ToolOutputTail()
    for n in 1...100 { tail.append("line \(n)\n", stream: .stdout) }
    #expect(tail.shownLines.count < ToolOutputTail.maxLines)
    #expect(tail.shownLines.last?.text == "line 100")
    #expect(tail.linesDropped > 0)
    tail.append(String(repeating: "x", count: 5000), stream: .stdout)
    #expect(tail.shownLines.last?.text.count == ToolOutputTail.maxLineLength)
    tail.append("", stream: .stdout, dropped: 100)
    tail.append("", stream: .stderr, dropped: 20)
    #expect(tail.dropped == 120)
    #expect(ToolOutputTail().isEmpty)
  }

  // MARK: The transcript

  private func running() -> MicaTranscript {
    let transcript = MicaTranscript()
    transcript.started()
    return transcript
  }

  private func apply(_ transcript: MicaTranscript, _ messages: MicaMessage...) {
    for message in messages { transcript.apply(.message(message)) }
  }

  private func banner(_ call: String?) -> MicaMessage {
    .toolBanner(name: "RUN SHELL", args: "make", attention: .plain, tool: "run-shell", call: call)
  }

  private func output(_ call: String, _ text: String, tail: Bool = false) -> MicaMessage {
    .toolOutput(call: call, stream: .stdout, text: text, tail: tail)
  }

  @Test func theOutputRidesItsCallsRowUntilTheResult() throws {
    let t = running()
    apply(t, banner("c1"), output("c1", "one\n"), output("c1", "two\n"))
    let row = try #require(t.entries.last?.id)
    #expect(t.liveOutput(forEntry: row).map(texts) == ["one", "two"])
    #expect(t.entries.count == 1, "no rows of its own")
    apply(t, .toolResult(tool: "run-shell", ok: false, summary: "exit code 2", call: "c1"))
    #expect(t.liveOutput(forEntry: row) == nil, "the result takes its place")
    #expect(t.entries.last?.content == .tool(name: "RUN SHELL", args: "make", attention: .plain, log: ["failed (exit 2)"]))
    apply(t, output("c1", "late\n"))
    #expect(t.liveOutput.isEmpty, "nothing after the result")
  }

  @Test func aCallWithNoRowIsIgnoredAndATailReplaces() throws {
    let t = running()
    apply(t, output("nobody", "x\n"), banner(nil), output("mica-1", "x\n"))
    #expect(t.liveOutput.isEmpty, "unknown calls, and a banner with none")
    apply(t, banner("c2"), output("c2", "old\n"), output("c2", "new\n", tail: true))
    let row = try #require(t.entries.last?.id)
    #expect(t.liveOutput(forEntry: row).map(texts) == ["new"])
  }

  @Test func resultsFindTheirOwnCallsRows() throws {
    let t = running()
    apply(t, banner("a"))
    let first = try #require(t.entries.last?.id)
    apply(t, banner("b"), output("a", "for a\n"), output("b", "for b\n"))
    let second = try #require(t.entries.last?.id)
    apply(t, .toolResult(tool: "read-file", ok: true, summary: "read a", call: "a"))
    #expect(t.liveOutput(forEntry: first) == nil)
    #expect(t.liveOutput(forEntry: second).map(texts) == ["for b"])
    #expect(t.entries.first?.content == .tool(name: "RUN SHELL", args: "make", attention: .plain, log: ["→ read a"]))
  }

  @Test func theTurnsEndOrAnExitDropsIt() {
    let t = running()
    apply(t, banner("c"), output("c", "x\n"))
    apply(t, .prompt(percent: 0, provider: "", conversation: ""))
    #expect(t.liveOutput.isEmpty)
    apply(t, output("c", "y\n"))
    #expect(t.liveOutput.isEmpty, "the call is forgotten too")
    apply(t, banner("d"), output("d", "x\n"))
    t.apply(.exited(0))
    #expect(t.liveOutput.isEmpty)
  }

  @Test func aLateWatchersTailFindsTheReplayedCall() throws {
    let t = running()
    let call = MicaRecordEntry(
      seq: 1, at: "t", body: .toolCall(callID: "c9", tool: "run-shell", arguments: ["command": .string("make")]))
    let done = MicaRecordEntry(
      seq: 2, at: "t", body: .toolCall(callID: "c8", tool: "read-file", arguments: [:]))
    let result = MicaRecordEntry(
      seq: 3, at: "t", body: .toolResult(callID: "c8", tool: "read-file", ok: true, content: "x", attachments: []))
    apply(
      t, .historyBegin(conversation: "s", reason: .start), .history(call), .history(done),
      .history(result), .historyDone(omitted: 0), output("c9", "so far\n", tail: true),
      output("c8", "not running\n"))
    let row = try #require(t.entries.first { if case .tool(name: "RUN SHELL", _, _, _, _) = $0.content { true } else { false } })
    #expect(t.liveOutput(forEntry: row.id).map(texts) == ["so far"])
    #expect(t.liveOutput.count == 1, "the finished call takes none")
    apply(t, .toolResult(tool: "run-shell", ok: true, summary: "exit code 0", call: "c9"))
    #expect(t.liveOutput.isEmpty)
  }
}
