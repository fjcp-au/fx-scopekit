import Testing

import MacsSharedCore

/// The rule every reader applies to untrusted text (`UntrustedText.display`).
struct UntrustedTextTests {
  @Test func controlCharactersAreDroppedAndTheLengthIsCapped() {
    #expect(UntrustedText.display("ok") == "ok")
    #expect(UntrustedText.display("a\u{1B}b\nc\u{7}") == "abc")
    #expect(UntrustedText.display(String(repeating: "y", count: 40))?.count == 32)
    #expect(UntrustedText.display(String(repeating: "y", count: 5), max: 3) == "yyy")
    #expect(UntrustedText.display("\u{7}\u{1B}") == nil)
    #expect(UntrustedText.display("") == nil)
    #expect(UntrustedText.display(nil) == nil)
  }

  @Test func formatCharactersAreDropped() {
    #expect(UntrustedText.display("a\u{202E}b") == "ab", "a right-to-left override goes")
    #expect(UntrustedText.display("\u{200B}") == nil, "a zero-width space leaves nothing")
  }

  @Test func theCutFallsOnACharacterNotInsideOne() {
    // "e" plus a combining accent is one character: 32 of them, each two scalars.
    let accented = String(repeating: "e\u{301}", count: 40)
    let cut = UntrustedText.display(accented)
    #expect(cut?.count == 32)
    #expect(cut == String(repeating: "e\u{301}", count: 32))
  }
}
