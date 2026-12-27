import Testing

@testable import MacsShared

/// A Markdown file read as a document: what `parseDocument` adds to the transcript's
/// parser (front matter, pictures, rules, wikilinks), and heading anchors.
struct MarkdownDocumentTests {
  typealias Run = MarkdownBlock.Run

  private func kinds(_ markdown: String) -> [MarkdownBlock.Kind] {
    MarkdownBlocks.parseDocument(markdown).map(\.kind)
  }

  private func paragraph(_ markdown: String) -> [Run] {
    for kind in kinds(markdown) {
      if case .paragraph(let runs) = kind { return runs }
    }
    return []
  }

  // MARK: Front matter

  @Test func frontMatterBecomesASmallTable() {
    let blocks = kinds(
      """
      ---
      title: "Viewer sessions"
      status: open
      tags:
        - mac
        - phone
      ---
      # Heading
      """)
    guard case .table(let header, _, let rows) = blocks.first else {
      Issue.record("no table first: \(blocks)")
      return
    }
    #expect(header.count == 2)
    #expect(
      rows.map { $0.map { $0.map(\.text).joined() } } == [
        ["title", "Viewer sessions"], ["status", "open"], ["tags", "mac, phone"],
      ])
    #expect(
      blocks.dropFirst().first
        == .heading(level: 1, text: "Heading", runs: [Run(text: "Heading")]))
  }

  @Test func frontMatterThatIsntKeysAndValuesShowsAsCode() {
    let blocks = kinds("---\njust some words\n---\nbody")
    #expect(blocks.first == .code(language: "yaml", code: "just some words"))
  }

  @Test func aRuleLaterInTheFileIsNotFrontMatter() {
    let blocks = kinds("# Title\n\n---\n\ntext")
    #expect(
      blocks == [
        .heading(level: 1, text: "Title", runs: [Run(text: "Title")]), .rule,
        .paragraph(runs: [Run(text: "text")]),
      ])
  }

  // 175643: a heading is linked like a paragraph, and its plain text stays plain.
  @Test func aHeadingKeepsStrikethroughAndLinksWikilinks() {
    let blocks = kinds("# ~~old~~ see [[notes]]")
    guard case .heading(_, let text, let runs) = blocks.first else {
      Issue.record("not a heading")
      return
    }
    #expect(text == "old see [[notes]]")
    #expect(runs.first == Run(text: "old", strikethrough: true))
    #expect(runs.contains { $0.text == "notes" && $0.linkDestination == "wiki:notes" })
  }

  @Test func anUnclosedFrontMatterIsLeftAsItIs() {
    #expect(
      kinds("---\ntitle: x\n").contains { if case .table = $0 { true } else { false } } == false)
  }

  @Test func theTranscriptsParserIsUnchanged() {
    let blocks = MarkdownBlocks.parse("a\n\n---\n\n![alt](x.png)").map(\.kind)
    #expect(
      blocks == [
        .paragraph(runs: [Run(text: "a")]),
        .paragraph(runs: [Run(text: "alt", linkDestination: "x.png")]),
      ], "no rule, and a picture is its alt text")
  }

  // MARK: Pictures

  @Test func aPictureOnItsOwnLineIsAnImageBlock() {
    #expect(
      kinds("![The concepts](images/concepts.svg)") == [
        .image(source: "images/concepts.svg", alt: "The concepts")
      ])
  }

  @Test func picturesSharingAParagraphAreEachABlock() {
    #expect(
      kinds("![a](a.png)\n![b](b.png)") == [
        .image(source: "a.png", alt: "a"), .image(source: "b.png", alt: "b"),
      ])
  }

  @Test func aPictureAmongTextStaysItsAltTextLinked() {
    let runs = paragraph("See ![the plan](plan.png) here")
    #expect(runs.contains(Run(text: "the plan", linkDestination: "plan.png")))
  }


  @Test func aWikilinkCarriesItsTargetAsWritten() {
    let runs = paragraph("See [[viewer-sessions]] and [[other item|the other one]].")
    #expect(runs.contains(Run(text: "viewer-sessions", linkDestination: "wiki:viewer-sessions")))
    #expect(runs.contains(Run(text: "the other one", linkDestination: "wiki:other%20item")))
    #expect(runs.map(\.text).joined() == "See viewer-sessions and the other one.")
  }

  @Test func aWikilinkKeepsAPathAnExtensionAndAHeading() {
    #expect(MarkdownBlocks.wikilink("notes.txt")?.destination == "wiki:notes.txt")
    #expect(MarkdownBlocks.wikilink("z/AAA.md")?.destination == "wiki:z/AAA.md")
    #expect(MarkdownBlocks.wikilink("$/a/b")?.destination == "wiki:$/a/b")
    #expect(MarkdownBlocks.wikilink("design#Live reload")?.destination == "wiki:design#live-reload")
    #expect(MarkdownBlocks.wikilink("#Live reload")?.destination == "#live-reload")
    #expect(MarkdownBlocks.wikilink("  ") == nil)
  }

  @Test func aWikilinkTargetIsPercentDecodedOnce() {
    let destination = MarkdownBlocks.wikilink("a%20b.md")?.destination
    #expect(destination == "wiki:a%20b.md")
    #expect(destination.flatMap(WikiLink.parse)?.file == "a b.md")
    let percent = MarkdownBlocks.wikilink("100%")?.destination
    #expect(percent.flatMap(WikiLink.parse)?.file == "100%")
  }

  @Test func aWikiDestinationParsesBack() {
    let made = WikiLink.destination(file: "my notes/a b.md", heading: "top")
    #expect(made == "wiki:my%20notes/a%20b.md#top")
    let parsed = WikiLink.parse(made)
    #expect(parsed?.file == "my notes/a b.md")
    #expect(parsed?.heading == "top")
    #expect(WikiLink.parse("x.md") == nil)
    #expect(WikiLink.parse("wiki:") == nil)
    #expect(WikiLink.fallbackPath("a") == "a.md")
    #expect(WikiLink.fallbackPath("a.txt") == "a.txt")
  }

  @Test func bracketsInCodeAndInLinksAreLeftAlone() {
    let runs = paragraph("`[[not-a-link]]` and [a [[b]] c](x.md)")
    #expect(runs.contains(Run(text: "[[not-a-link]]", inlineCode: true)))
    #expect(!runs.contains { $0.linkDestination == "wiki:b" })
  }

  @Test func wikilinksInListsAndTablesLinkToo() {
    let blocks = kinds("- [[a]]\n\n| x |\n| - |\n| [[b]] |")
    guard case .bulletList(let items) = blocks.first, case .table(_, _, let rows) = blocks.last
    else {
      Issue.record("unexpected blocks: \(blocks)")
      return
    }
    #expect(items.first?.runs == [Run(text: "a", linkDestination: "wiki:a")])
    #expect(rows.first?.first == [Run(text: "b", linkDestination: "wiki:b")])
  }

  @Test func loneBracketsStayText() {
    #expect(
      paragraph("an array [[1, 2], [3]] here").map(\.text).joined() == "an array [[1, 2], [3]] here"
    )
  }

  // MARK: Task lists

  @Test func taskListItemsDrawTheirBoxInPlaceOfTheBullet() {
    guard case .bulletList(let items) = kinds("- [x] done\n- [ ] to do\n- plain").first else {
      Issue.record("no list")
      return
    }
    #expect(items.map { $0.runs.map(\.text).joined() } == ["done", "to do", "plain"])
    #expect(items.map(\.checked) == [true, false, nil])
  }


  @Test func aHeadingsAnchorIsItsSlug() {
    #expect(MarkdownBlocks.slug("Live reload") == "live-reload")
    #expect(MarkdownBlocks.slug("What's new in v1.2?") == "whats-new-in-v12")
    #expect(MarkdownBlocks.slug("snake_case and-dash") == "snake_case-and-dash")
  }
}
