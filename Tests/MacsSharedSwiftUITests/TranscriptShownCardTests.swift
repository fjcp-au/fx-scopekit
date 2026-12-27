import Foundation
import Testing

@testable import MacsSharedSwiftUI

/// A link in a shown card goes where its card's `base` says (item 084235).
struct TranscriptShownCardTests {
  private func target(_ link: String, base: String? = "$/docs/") -> String? {
    TranscriptShownCard.target(of: URL(string: link)!, base: base)?.absoluteString
  }

  @Test func aLinkWithASchemeIsUnchanged() {
    #expect(target("https://example.com/a") == "https://example.com/a")
  }

  @Test func aRelativeLinkBecomesAPathAgainstTheBase() {
    #expect(target("notes.md") == "$/docs/notes.md")
    #expect(target("../x.md") == "$/x.md")
    #expect(target("my%20notes.md") == "$/docs/my%20notes.md")
  }

  @Test func aLinkWithNoPathInTheMicrospaceIsDropped() {
    #expect(target("notes.md", base: nil) == nil)
    #expect(target("../../x.md") == nil)
  }
}
