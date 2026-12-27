import Foundation
import Testing

@testable import MicroProtocol

/// The MICA core's `show` (item 084235), from the wire lines: a live `tool-result` with `show`
/// and the `history` entry the core records for it draw the same card, for each format and
/// with and without a `base`. The Claude core shows no cards this wave.
@MainActor
struct ShownReplayTests {
  nonisolated static let shows = [
    ##"{"format":"markdown","text":"# Hi","base":"$/docs/"}"##,
    #"{"format":"text","text":"line 1\nline 2","base":"$/"}"#,
    #"{"text":"plain"}"#,
  ]

  private func cards(_ lines: [String]) -> [MicaTranscript.Content] {
    let t = MicaTranscript()
    t.started()
    for line in lines {
      if let message = MicaMessage(line: line) { t.apply(.message(message)) }
    }
    return t.entries.map(\.content).filter { if case .shown = $0 { true } else { false } }
  }

  @Test(arguments: ShownReplayTests.shows)
  func aLiveResultAndItsRecordedEntryDrawTheSameCard(show: String) {
    let live = cards([
      #"{"type":"tool-banner","name":"READ FILE","args":"docs/a.md","attention":"plain","tool":"read-file","arguments":{"path":"docs/a.md"},"call":"c1"}"#,
      #"{"type":"tool-result","tool":"read-file","ok":true,"summary":"x","call":"c1","show":\#(show)}"#,
    ])
    let replayed = cards([
      #"{"type":"history-begin","conversation":"s","reason":"start"}"#,
      #"{"type":"history","entry":{"kind":"tool_call","seq":1,"at":"t","call_id":"c1","tool":"read-file","arguments":{"path":"docs/a.md"}}}"#,
      #"{"type":"history","entry":{"kind":"tool_result","seq":2,"at":"t","call_id":"c1","tool":"read-file","ok":true,"content":"x","show":\#(show)}}"#,
      #"{"type":"history-done","omitted":0}"#,
    ])
    #expect(live.count == 1)
    #expect(live == replayed)
  }

  @Test func aResultWithoutShowDrawsNoCardLiveOrReplayed() {
    let banner =
      #"{"type":"tool-banner","name":"T","args":"a","attention":"plain","tool":"t","arguments":{},"call":"c1"}"#
    #expect(
      cards([banner, #"{"type":"tool-result","tool":"t","ok":true,"summary":"","call":"c1"}"#])
        .isEmpty)
    #expect(
      cards([
        #"{"type":"history-begin","conversation":"s","reason":"start"}"#,
        #"{"type":"history","entry":{"kind":"tool_call","seq":1,"at":"t","call_id":"c1","tool":"t","arguments":{}}}"#,
        #"{"type":"history","entry":{"kind":"tool_result","seq":2,"at":"t","call_id":"c1","tool":"t","ok":true,"content":"x"}}"#,
        #"{"type":"history-done","omitted":0}"#,
      ]).isEmpty)
  }
}
