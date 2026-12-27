import Foundation
import MicroProtocol
import Testing

/// `show` on a `tool-result` and a `tool_result` entry (fx-microprotocol 8.1.0, item 084235):
/// the wire, the card's label, and the transcript's card under the call.
@MainActor
struct ShownTextTests {
  // MARK: The wire

  @Test func aToolResultDecodesItsShow() {
    let line =
      #"{"type":"tool-result","tool":"output-show","ok":true,"summary":"x","call":"c1","show":{"format":"markdown","text":"Hi","base":"$/docs/"}}"#
    #expect(
      MicaMessage(line: line)
        == .toolResult(
          tool: "output-show", ok: true, summary: "x", call: "c1",
          show: ShownText(format: .markdown, text: "Hi", base: "$/docs/")))
  }

  @Test func showIsReadLeniently() {
    func shown(_ show: String) -> ShownText? {
      let line = ##"{"type":"tool-result","tool":"t","ok":true,"summary":"","show":"## + show + "}"
      guard case .toolResult(_, _, _, _, _, _, let value)? = MicaMessage(line: line) else { return nil }
      return value
    }
    #expect(shown(#"{"text":"a"}"#) == ShownText(text: "a"), "markdown by default, no base")
    #expect(shown(#"{"format":"text","text":"a","base":""}"#) == ShownText(format: .text, text: "a"))
    #expect(shown(#"{"format":"html","text":"<b>"}"#)?.format == .text, "an unknown format is plain text")
    #expect(shown(#"{"format":"text"}"#) == nil, "no text: no card")
    #expect(shown("3") == nil, "not an object")
  }

  @Test func anEntryDecodesItsShow() {
    let line =
      #"{"type":"history","entry":{"kind":"tool_result","seq":3,"at":"t","call_id":"c","tool":"output-show","ok":true,"content":"x","show":{"format":"text","text":"log","base":"$/"}}}"#
    guard case .history(let entry)? = MicaMessage(line: line),
      case .toolResult(_, _, _, _, _, let show) = entry.body
    else {
      Issue.record("not a tool_result entry")
      return
    }
    #expect(show == ShownText(format: .text, text: "log", base: "$/"))
  }

  // MARK: The label

  @Test func theLabelComesFromTheCallsArguments() {
    #expect(ShownText.label(arguments: ["command": .string("make test")]) == "Output of make test")
    #expect(ShownText.label(arguments: ["path": .string("docs/a.md")]) == "docs/a.md")
    #expect(ShownText.label(arguments: ["command": .string("")]) == "Output")
    #expect(ShownText.label(arguments: nil) == "Output")
  }

  // MARK: The transcript

  private let show = ShownText(format: .text, text: "line 1\nline 2", base: "$/")

  private func shownRows(_ t: MicaTranscript) -> [MicaTranscript.Content] {
    t.entries.map(\.content).filter { if case .shown = $0 { true } else { false } }
  }

  @Test func aLiveResultAddsACardAfterItsCallsRow() {
    let t = MicaTranscript()
    t.started()
    t.apply(
      .message(
        .toolBanner(
          name: "RUN SHELL", args: "make", attention: .plain, tool: "run-shell",
          arguments: ["command": .string("make")], call: "c1")))
    t.apply(.message(.toolResult(tool: "run-shell", ok: true, summary: "exit code 0", call: "c1", show: show)))
    #expect(shownRows(t) == [.shown(label: "Output of make", show)])
    guard case .shown? = t.entries.last?.content else {
      Issue.record("the card is last")
      return
    }
  }

  @Test func aResultWithNoShowAddsNoCard() {
    let t = MicaTranscript()
    t.started()
    t.apply(.message(.toolResult(tool: "run-shell", ok: true, summary: "", call: "c1")))
    #expect(shownRows(t).isEmpty)
  }

  @Test func aReplayedResultAddsACardToo() {
    let t = MicaTranscript()
    t.started()
    let call = MicaRecordEntry(
      seq: 1, at: "t",
      body: .toolCall(callID: "c9", tool: "read-file", arguments: ["path": .string("docs/a.md")]))
    let result = MicaRecordEntry(
      seq: 2, at: "t",
      body: .toolResult(
        callID: "c9", tool: "read-file", ok: true, content: "x", attachments: [], show: show))
    for message in [
      MicaMessage.historyBegin(conversation: "s", reason: .start), .history(call), .history(result),
      .historyDone(omitted: 0),
    ] {
      t.apply(.message(message))
    }
    #expect(shownRows(t) == [.shown(label: "docs/a.md", show)])
  }

  @Test func theCardsCopyIsItsLabelAndText() {
    let t = MicaTranscript()
    t.started()
    t.apply(.message(.toolResult(tool: "t", ok: true, summary: "", call: "c", show: show)))
    #expect(shownRows(t).count == 1)
    #expect(t.entries.last.map { t.text($0.content) } == "Output\nline 1\nline 2")
  }
}
