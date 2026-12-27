import MacsSharedCore
import Testing

/// A relative link in a shown card (item 084235) resolves against the card's `base`.
struct ShownLinkTests {
  @Test func aRelativeLinkResolvesAgainstTheBase() {
    #expect(ShownLink.resolve("b.md", base: "$/docs/") == "$/docs/b.md")
    #expect(ShownLink.resolve("./b.md", base: "$/docs/") == "$/docs/b.md")
    #expect(ShownLink.resolve("../README.md", base: "$/docs/") == "$/README.md")
    #expect(ShownLink.resolve("sub/", base: "$/docs/") == "$/docs/sub/")
    #expect(ShownLink.resolve("a.md", base: "$/") == "$/a.md")
  }

  @Test func theQueryAndFragmentAreDropped() {
    #expect(ShownLink.resolve("b.md#top", base: "$/docs/") == "$/docs/b.md")
    #expect(ShownLink.resolve("b.md?x=1", base: "$/docs/") == "$/docs/b.md")
  }

  @Test func percentEscapesAreDecoded() {
    #expect(ShownLink.resolve("my%20notes.md", base: "$/docs/") == "$/docs/my notes.md")
  }

  @Test func aColonBeforeAnySlashReadsAsAScheme() {
    #expect(ShownLink.resolve("notes:v2.md", base: "$/") == nil)
    #expect(ShownLink.resolve("./notes:v2.md", base: "$/") == "$/notes:v2.md")
  }

  @Test func aRootedLinkIsTheMicrospacesRoot() {
    #expect(ShownLink.resolve("$/a/b.md", base: nil) == "$/a/b.md")
    #expect(ShownLink.resolve("/a/b.md", base: "$/docs/") == "$/a/b.md")
  }

  @Test func whatIsNotAPathInTheMicrospaceIsNil() {
    #expect(ShownLink.resolve("https://example.com/a", base: "$/") == nil)
    #expect(ShownLink.resolve("mailto:a@b.c", base: "$/") == nil)
    #expect(ShownLink.resolve("#section", base: "$/") == nil)
    #expect(ShownLink.resolve("", base: "$/") == nil)
    #expect(ShownLink.resolve("b.md", base: nil) == nil, "no base: outside the microspace")
    #expect(ShownLink.resolve("../../x", base: "$/docs/") == nil, "climbs out")
  }
}
