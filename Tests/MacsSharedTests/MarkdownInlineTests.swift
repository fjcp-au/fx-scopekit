import Testing

@testable import MacsShared

/// GFM's bare-URL autolinks (with the trailing-punctuation rule) and `~~strikethrough~~`, as
/// the shared renderer's inline runs carry them: the contract of "markdown officially" (a
/// bare `https://…` is a link, struck text is drawn struck).
struct MarkdownInlineTests {
  typealias Run = MarkdownBlock.Run

  private func paragraphRuns(_ markdown: String) -> [Run] {
    for block in MarkdownBlocks.parse(markdown) {
      if case .paragraph(let runs) = block.kind { return runs }
    }
    return []
  }

  private func linked(_ runs: [Run]) -> [(text: String, destination: String)] {
    runs.compactMap { run in run.linkDestination.map { (run.text, $0) } }
  }

  private func plain(_ runs: [Run]) -> String {
    runs.filter { $0.linkDestination == nil }.map(\.text).joined()
  }

  // MARK: Bare URLs

  @Test func aBareURLIsALink() {
    let runs = paragraphRuns("Read https://example.com/docs/page now")
    let links = linked(runs)
    #expect(links.count == 1)
    #expect(links.first?.text == "https://example.com/docs/page")
    #expect(links.first?.destination == "https://example.com/docs/page")
    #expect(plain(runs) == "Read  now")
  }

  @Test func anHTTPURLIsALinkToo() {
    #expect(linked(paragraphRuns("go to http://example.org/x")).first?.destination == "http://example.org/x")
  }

  @Test func trailingPunctuationIsNotPartOfTheLink() {
    for (markdown, url, after) in [
      ("See https://example.com/a.", "https://example.com/a", "."),
      ("See https://example.com/a, then", "https://example.com/a", ", then"),
      ("Is it https://example.com/a?", "https://example.com/a", "?"),
      ("Wow https://example.com/a!", "https://example.com/a", "!"),
      ("Both https://example.com/a: here", "https://example.com/a", ": here"),
      ("And https://example.com/a; next", "https://example.com/a", "; next"),
    ] {
      let runs = paragraphRuns(markdown)
      #expect(linked(runs).map(\.text) == [url], "\(markdown)")
      #expect(runs.last?.text.hasPrefix(after) == true, "\(markdown): the punctuation stays text")
    }
  }

  @Test func aClosingParenthesisOutsideTheURLIsNotLinked() {
    let runs = paragraphRuns("(see https://example.com/a)")
    #expect(linked(runs).map(\.text) == ["https://example.com/a"])
    #expect(runs.last?.text == ")")
  }

  @Test func aBalancedParenthesisStaysInTheURL() {
    let runs = paragraphRuns("https://en.wikipedia.org/wiki/Foo_(bar) is it")
    #expect(linked(runs).map(\.text) == ["https://en.wikipedia.org/wiki/Foo_(bar)"])
  }

  @Test func aQueryStringStaysInTheURL() {
    let url = "https://example.com/search?q=swift&page=2#top"
    #expect(linked(paragraphRuns("Look: \(url).")).map(\.text) == [url])
  }

  @Test func wwwIsALinkToHTTP() {
    let links = linked(paragraphRuns("at www.example.com today"))
    #expect(links.first?.text == "www.example.com")
    #expect(links.first?.destination == "http://www.example.com")
  }

  @Test func anAngleBracketURLIsALink() {
    #expect(linked(paragraphRuns("<https://example.com/a>")).first?.destination == "https://example.com/a")
  }

  @Test func aURLInCodeIsNotALink() {
    #expect(linked(paragraphRuns("`https://example.com/a`")).isEmpty)
  }

  @Test func aWrittenLinkKeepsItsOwnDestination() {
    let links = linked(paragraphRuns("[the docs](https://example.com/docs)"))
    #expect(links.map(\.text) == ["the docs"])
    #expect(links.first?.destination == "https://example.com/docs")
  }

  @Test func aBareURLInAListItemIsALink() {
    var found: [Run] = []
    for block in MarkdownBlocks.parse("- see https://example.com/a.") {
      if case .bulletList(let items) = block.kind { found = items.first?.runs ?? [] }
    }
    #expect(linked(found).map(\.text) == ["https://example.com/a"])
  }

  // MARK: Strikethrough

  @Test func doubleTildesStrikeTheText() {
    let runs = paragraphRuns("keep ~~gone~~ kept")
    #expect(runs.filter(\.strikethrough).map(\.text) == ["gone"])
    #expect(runs.filter { !$0.strikethrough }.map(\.text).joined() == "keep  kept")
  }

  @Test func strikethroughNestsWithBoldAndALink() {
    let runs = paragraphRuns("~~**both** and [link](https://example.com)~~")
    #expect(runs.allSatisfy { $0.strikethrough })
    #expect(runs.contains { $0.bold && $0.text == "both" })
    #expect(runs.contains { $0.linkDestination == "https://example.com" })
  }

  @Test func aLoneTildeIsNotStrikethrough() {
    let runs = paragraphRuns("about ~5 minutes")
    #expect(!runs.contains { $0.strikethrough })
    #expect(runs.map(\.text).joined() == "about ~5 minutes")
  }

  /// GFM's strikethrough takes one or two tildes (its spec's example: `~there~`), so a pair
  /// of single tildes in running text strikes the text between them.
  @Test func aPairOfSingleTildesStrikesToo() {
    #expect(paragraphRuns("~gone~").allSatisfy { $0.strikethrough })
  }

  // MARK: Where the autolink applies

  @Test func aURLWithUnderscoresStaysOneLink() {
    let url = "https://example.com/a_b_c/d_e"
    let runs = paragraphRuns("see \(url) ok")
    #expect(linked(runs).map(\.text) == [url])
  }

  @Test func aBareURLKeepsTheStyleAroundIt() {
    let runs = paragraphRuns("**bold https://example.com/a** end")
    let link = runs.first { $0.linkDestination != nil }
    #expect(link?.bold == true)
    #expect(link?.text == "https://example.com/a")
  }

  @Test func theTextOfAWrittenLinkIsNotLinkedAgain() {
    let runs = paragraphRuns("[https://a.example](https://b.example) after")
    #expect(linked(runs).map(\.destination) == ["https://b.example"])
  }

  @Test func aBareURLInATableCellOrAQuoteIsALink() {
    var cell: [Run] = []
    var quoted: [Run] = []
    for block in MarkdownBlocks.parse("| a |\n|---|\n| https://example.com/t |\n\n> see https://example.com/q.") {
      switch block.kind {
      case .table(_, _, let rows): cell = rows.first?.first ?? []
      case .quote(let runs): quoted = runs
      default: break
      }
    }
    #expect(linked(cell).map(\.text) == ["https://example.com/t"])
    #expect(linked(quoted).map(\.text) == ["https://example.com/q"])
  }

  @Test func aURLRightAfterCodeOrALinkIsNotLinked() {
    #expect(linked(paragraphRuns("`code`https://example.com/a")).isEmpty)
    #expect(linked(paragraphRuns("[a](https://u.example)https://example.com/a")).map(\.text) == ["a"])
    #expect(linked(paragraphRuns("`code` https://example.com/a")).map(\.text) == ["https://example.com/a"])
  }

  @Test func aCapitalSchemeAndAShortHostLink() {
    #expect(linked(paragraphRuns("HTTPS://Example.com/A")).map(\.destination) == ["HTTPS://Example.com/A"])
    #expect(linked(paragraphRuns("on http://localhost:3000/x ok")).map(\.text) == ["http://localhost:3000/x"])
  }

  @Test func aSchemeWithNothingAfterItIsNotALink() {
    #expect(linked(paragraphRuns("see www. and https://. ok")).isEmpty)
  }

  @Test func textWithoutAURLIsUntouched() {
    let runs = paragraphRuns("nothing at https:// or www. here, and a@localhost")
    #expect(linked(runs).isEmpty)
    #expect(runs.map(\.text).joined() == "nothing at https:// or www. here, and a@localhost")
  }
}
