import SwiftUI
import Testing

@testable import MacsShared
@testable import MacsSharedSwiftUI

/// The switch for selectable transcript text. What SwiftUI draws for `.textSelection` is not
/// visible to a test, so these pin the value, its default and that the views build either way.
@MainActor
struct TextSelectionSwitchTests {
  @Test func selectionIsOnUnlessTurnedOff() {
    var values = EnvironmentValues()
    #expect(values.transcriptTextSelectionEnabled, "the default is on, so isos keeps it")
    values.transcriptTextSelectionEnabled = false
    #expect(!values.transcriptTextSelectionEnabled)
    values.transcriptTextSelectionEnabled = true
    #expect(values.transcriptTextSelectionEnabled)
  }

  @Test func aCodeBlockBuildsWithSelectionOnAndOff() {
    let block = TranscriptCodeBlockView(language: "swift", code: "let x = 1\n")
    // Rendering a view runs its body, and with it the switch's branch.
    for enabled in [true, false] {
      let renderer = ImageRenderer(
        content: block.environment(\.transcriptTextSelectionEnabled, enabled))
      #expect(renderer.cgImage != nil, "it renders with selection \(enabled ? "on" : "off")")
    }
  }
}
