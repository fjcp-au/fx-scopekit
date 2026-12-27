import SwiftUI
import Testing

@testable import MacsShared
@testable import MacsSharedCore
@testable import MacsSharedSwiftUI

// 175643: a heading's runs keep strikethrough, and bold, italic and code runs wear the
// heading's weight instead of falling back to regular.
@Suite("HeadingRuns")
@MainActor
struct HeadingRunsTests {
  private func fonts(_ runs: [MarkdownBlock.Run], weight: Font.Weight?) -> [Font?] {
    TranscriptRunView.segments(runs, style: TranscriptStyle(), weight: weight)
      .flatMap { $0.text.runs.map(\.font) }
  }

  @Test func aStruckRunKeepsItsStrikethrough() {
    let runs = [MarkdownBlock.Run(text: "x", strikethrough: true)]
    let segment = TranscriptRunView.segments(runs, style: TranscriptStyle(), weight: .bold)
    #expect(segment.first?.text.runs.first?.strikethroughStyle != nil)
  }

  @Test func anItalicRunWearsTheHeadingsWeight() {
    let runs = [MarkdownBlock.Run(text: "x", italic: true)]
    #expect(fonts(runs, weight: .bold) != fonts(runs, weight: nil))
    #expect(fonts(runs, weight: .bold) != fonts(runs, weight: .semibold))
  }

  @Test func aCodeRunWearsTheHeadingsWeight() {
    let runs = [MarkdownBlock.Run(text: "x", inlineCode: true)]
    #expect(fonts(runs, weight: .bold) != fonts(runs, weight: nil))
  }

  @Test func theHeadingWeightHasOneHome() {
    #expect(TranscriptStyle.headingFontWeight(level: 1) == .bold)
    #expect(TranscriptStyle.headingFontWeight(level: 3) == .semibold)
  }
}
