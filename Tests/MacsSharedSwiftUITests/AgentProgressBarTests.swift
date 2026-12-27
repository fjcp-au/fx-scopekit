import SwiftUI
import Testing

@testable import MacsShared
@testable import MacsSharedSwiftUI

@Suite("AgentProgressBar")
@MainActor
struct AgentProgressBarTests {
  @Test func theFillIsAFractionOfTheWidthAndClamped() {
    #expect(AgentProgressBar.fillWidth(fraction: 0.5, width: 36) == 18)
    #expect(AgentProgressBar.fillWidth(fraction: 0, width: 36) == 0)
    #expect(AgentProgressBar.fillWidth(fraction: 1, width: 36) == 36)
    #expect(AgentProgressBar.fillWidth(fraction: 2, width: 36) == 36)
    #expect(AgentProgressBar.fillWidth(fraction: -1, width: 36) == 0)
  }

  @Test func aStaleBarIsTheSameBlueAsAFreshOne() {
    #expect(AgentProgressBar.fillColor(stale: false) == Color.standardBlue)
    #expect(AgentProgressBar.fillColor(stale: true) == Color.standardBlue, "fainter, never grey")
  }

  @Test func itDefaultsToASmallBar() {
    let bar = AgentProgressBar(fraction: 0.5)
    #expect(bar.width == 36 && bar.height == 4)
    #expect(!bar.stale && bar.text.isEmpty)
  }

  @Test func aBarRendersAtItsSize() {
    let bar = ImageRenderer(content: AgentProgressBar(fraction: 0.5, text: "1 of 2"))
    bar.scale = 1
    #expect(bar.cgImage?.width == 36)
    #expect(bar.cgImage?.height == 4)
  }
}
