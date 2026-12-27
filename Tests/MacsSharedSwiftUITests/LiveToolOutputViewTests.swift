import MacsSharedSwiftUI
import Testing

@Suite("LiveToolOutputView")
struct LiveToolOutputViewTests {
  typealias Line = LiveToolOutputView.Line

  @Test func shownKeepsTheNewestLines() {
    let lines = (1...15).map { Line("line \($0)") }
    let shown = LiveToolOutputView.shown(lines, maxLines: LiveToolOutputView.compactLines)
    #expect(shown.lines.count == 12)
    #expect(shown.lines.first?.text == "line 4", "the oldest go")
    #expect(shown.lines.last?.text == "line 15")
    #expect(shown.hidden == 3)
  }

  @Test func shownLeavesAShortTailAlone() {
    let lines = [Line("a"), Line("b", isError: true)]
    let shown = LiveToolOutputView.shown(lines, maxLines: LiveToolOutputView.regularLines)
    #expect(shown.lines == lines)
    #expect(shown.hidden == 0)
  }

  @Test func shownAlwaysKeepsOneLine() {
    let shown = LiveToolOutputView.shown([Line("a"), Line("b")], maxLines: 0)
    #expect(shown.lines == [Line("b")])
    #expect(shown.hidden == 1)
  }

  @Test func noteSaysWhatIsLeftOut() {
    #expect(LiveToolOutputView.note(linesDropped: 0, bytesDropped: 0) == nil, "nothing left out")
    #expect(LiveToolOutputView.note(linesDropped: 3, bytesDropped: 0) == "… earlier lines not shown")
    let skipped = LiveToolOutputView.note(linesDropped: 0, bytesDropped: 5000)
    #expect(skipped?.hasSuffix("skipped") == true)
    #expect(skipped?.contains("KB") == true)
    #expect(
      LiveToolOutputView.note(linesDropped: 1, bytesDropped: 5000)?.hasPrefix("… earlier lines not shown, ") == true)
  }
}
