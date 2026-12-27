import MacsShared
import XCTest

// The parser behind the answer views: the constructs MICA's answers actually
// use, parsed to display blocks; unknown input degrades instead of throwing.
final class MarkdownBlocksTests: XCTestCase {
  private func parse(_ markdown: String) -> [MarkdownBlock.Kind] {
    MarkdownBlocks.parse(markdown).map(\.kind)
  }

  func testPlainTextIsOneParagraph() {
    XCTAssertEqual(parse("hello"), [.paragraph(runs: [.init(text: "hello")])])
  }

  func testHeadingCarriesItsLevel() {
    XCTAssertEqual(
      parse("## Ship it"),
      [.heading(level: 2, text: "Ship it", runs: [.init(text: "Ship it")])]
    )
  }

  func testAHeadingKeepsItsInlineCode() {
    XCTAssertEqual(
      parse("### What `LinkedText` does"),
      [
        .heading(
          level: 3, text: "What LinkedText does",
          runs: [
            .init(text: "What "), .init(text: "LinkedText", inlineCode: true),
            .init(text: " does"),
          ])
      ]
    )
  }

  // 175643: a heading keeps its inline styles, as a paragraph does; `text` stays plain.
  func testAHeadingKeepsStrikethroughBoldItalicAndLinks() {
    XCTAssertEqual(
      parse("## ~~old~~ **new** *and* [site](https://x.org)"),
      [
        .heading(
          level: 2, text: "old new and site",
          runs: [
            .init(text: "old", strikethrough: true), .init(text: " "),
            .init(text: "new", bold: true), .init(text: " "),
            .init(text: "and", italic: true), .init(text: " "),
            .init(text: "site", linkDestination: "https://x.org"),
          ])
      ]
    )
  }

  func testInlineStylesBecomeRuns() {
    XCTAssertEqual(
      parse("plain **bold** *italic* `code` ~~gone~~"),
      [
        .paragraph(runs: [
          .init(text: "plain "),
          .init(text: "bold", bold: true),
          .init(text: " "),
          .init(text: "italic", italic: true),
          .init(text: " "),
          .init(text: "code", inlineCode: true),
          .init(text: " "),
          .init(text: "gone", strikethrough: true),
        ])
      ]
    )
  }

  func testLinkCarriesItsDestination() {
    XCTAssertEqual(
      parse("[MICA](https://example.com)"),
      [.paragraph(runs: [.init(text: "MICA", linkDestination: "https://example.com")])]
    )
  }

  func testBulletListSplitsItems() {
    XCTAssertEqual(
      parse("- one\n- two"),
      [.bulletList(items: [
        .init(runs: [.init(text: "one")]),
        .init(runs: [.init(text: "two")]),
      ])]
    )
  }

  func testNumberedListSplitsItems() {
    XCTAssertEqual(
      parse("1. one\n2. two"),
      [.numberedList(items: [
        .init(runs: [.init(text: "one")]),
        .init(runs: [.init(text: "two")]),
      ])]
    )
  }

  func testNestedListRidesItsItem() {
    XCTAssertEqual(
      parse("- one\n  - one-a"),
      [.bulletList(items: [
        MarkdownBlock.Kind.Item(
          runs: [.init(text: "one")],
          nested: [
            MarkdownBlock(kind: .bulletList(items: [
              MarkdownBlock.Kind.Item(runs: [.init(text: "one-a")]),
            ])),
          ]
        ),
      ])]
    )
  }

  func testQuoteFlattensItsParagraph() {
    XCTAssertEqual(parse("> careful"), [.quote(runs: [.init(text: "careful")])])
  }

  func testCodeBlockKeepsLanguageAndFence() {
    XCTAssertEqual(
      parse("```swift\nlet x = 1\n```"),
      [.code(language: "swift", code: "let x = 1\n")]
    )
  }

  func testThematicBreakIsDropped() {
    XCTAssertTrue(parse("above\n\n---\n\nbelow").allSatisfy {
      if case .paragraph = $0 { return true }
      return false
    })
  }

  func testHTMLBlockDegradesToCode() {
    // cmark: an HTML *block* needs a block-level tag (inline tags are inline runs).
    XCTAssertEqual(
      parse("<div>x</div>"),
      [.code(language: nil, code: "<div>x</div>")]
    )
  }

  func testInlineHTMLBecomesPlainRuns() {
    XCTAssertEqual(
      parse("a <b>raw</b> b"),
      [.paragraph(runs: [
        .init(text: "a "), .init(text: "<b>"), .init(text: "raw"), .init(text: "</b>"),
        .init(text: " b"),
      ])]
    )
  }

  func testTablePadsRaggedRowsAndKeepsAlignment() {
    let parsed = parse(
      """
      | a | b |
      | -- | :--: |
      | 1 |
      """
    )
    guard case .table(let header, let alignments, let rows) = parsed.first else {
      return XCTFail("expected a table, got \(parsed)")
    }
    XCTAssertEqual(header.count, 2)
    XCTAssertEqual(alignments, [.leading, .center])
    XCTAssertEqual(rows.first?.count, 2)  // the ragged row padded to the header's width
  }
}
