import Testing

@testable import MacsSharedCore

/// `LabelCase` (backlog 133553, `ui-label-capitalization.md`): sentence style for a part built
/// from data, an identifier left alone.
struct LabelCaseTests {
  @Test(arguments: [
    ("large", "Large"), ("some new window", "Some new window"), ("idle", "Idle"),
    ("x", "X"), ("élan vital", "Élan vital"),
  ])
  func aPlainLowercaseFirstWordTakesACapital(text: String, expected: String) {
    #expect(LabelCase.sentence(text) == expected)
  }

  @Test(arguments: [
    "claude-code-opus", "arch/comms", "run-shell", "5-hour", "v1.2", "file.swift", "snake_case",
    "/restart", "⌥↩ New message",
  ])
  func anIdentifierIsLeftAlone(text: String) {
    #expect(LabelCase.sentence(text) == text)
  }

  @Test(arguments: ["Large", "macOS", "FXMacroscope", "Weekly Opus", "iPhone"])
  func aWordWithACapitalIsLeftAlone(text: String) {
    #expect(LabelCase.sentence(text) == text)
  }

  @Test func onlyTheFirstWordChanges() {
    #expect(LabelCase.sentence("adds to the queued message") == "Adds to the queued message")
    #expect(LabelCase.sentence("large claude-code-opus") == "Large claude-code-opus")
  }

  @Test func emptyAndSpaceLedTextIsLeftAlone() {
    #expect(LabelCase.sentence("") == "")
    #expect(LabelCase.sentence(" large") == " large")
  }
}
