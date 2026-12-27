import SwiftUI
import Testing

@testable import MacsShared
@testable import MacsSharedSwiftUI

/// `TranscriptMarkdownBlocks`: `TranscriptMarkdownView` with a hook on each top-level block.
@MainActor
struct TranscriptMarkdownBlocksTests {
  private static let markdown = """
    # Title

    A paragraph with `code`.

    - one
    - two

    ```swift
    let x = 1
    ```

    > quoted
    """

  /// What the hook was given, in order of arrival.
  private final class Seen {
    var blocks: [MarkdownBlock] = []
  }

  private func render<V: View>(_ view: V) -> CGSize? {
    guard let image = ImageRenderer(content: view.frame(width: 300)).cgImage else { return nil }
    return CGSize(width: image.width, height: image.height)
  }

  @Test func theHookIsGivenEveryTopLevelBlock() {
    let seen = Seen()
    let view = TranscriptMarkdownBlocks(markdown: Self.markdown) { block, view in
      let _ = seen.blocks.append(block)
      view
    }
    #expect(render(view) != nil)
    let parsed = MarkdownBlocks.parse(Self.markdown)
    #expect(!parsed.isEmpty)
    for block in parsed {
      #expect(seen.blocks.contains(block), "every block reaches the hook: \(block.kind)")
    }
    #expect(seen.blocks.allSatisfy { parsed.contains($0) }, "and nothing else does")
  }

  @Test func theHookTellsTheKindsApart() {
    let seen = Seen()
    _ = render(
      TranscriptMarkdownBlocks(markdown: Self.markdown) { block, view in
        let _ = seen.blocks.append(block)
        view
      })
    var kinds = Set<String>()
    for block in seen.blocks {
      switch block.kind {
      case .heading: kinds.insert("heading")
      case .paragraph: kinds.insert("paragraph")
      case .bulletList: kinds.insert("bulletList")
      case .code: kinds.insert("code")
      case .quote: kinds.insert("quote")
      default: kinds.insert("other")
      }
    }
    #expect(kinds == ["heading", "paragraph", "bulletList", "code", "quote"])
  }

  /// `TranscriptMarkdownView` is built on `TranscriptMarkdownBlocks`, so this is true by
  /// construction: it pins that the default stays that and does not catch a drift from the
  /// view's older body.
  @Test func withNoChangeItDrawsWhatTheViewDraws() {
    let plain = render(TranscriptMarkdownView(markdown: Self.markdown))
    let hooked = render(TranscriptMarkdownBlocks(markdown: Self.markdown) { _, view in view })
    #expect(plain != nil)
    #expect(plain == hooked, "the stack, gap, font and frame are the same")
  }

  @Test func whatTheHookAddsIsDrawn() {
    let plain = render(TranscriptMarkdownView(markdown: Self.markdown))
    let padded = render(
      TranscriptMarkdownBlocks(markdown: Self.markdown) { _, view in view.padding(.vertical, 10) })
    #expect((padded?.height ?? 0) > (plain?.height ?? 0), "each block grew by its padding")
  }
}
