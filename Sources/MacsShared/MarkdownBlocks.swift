import Markdown

// The one parser for MICA's answers and Markdown documents, shared by the Mac pane and the
// phone's transcript. The block views that draw the blocks live in each app (backlog
// `20261115120427-code-split-e-shared-views`); this package keeps the parser.
// Both modules export Text/Link/Image; every ambiguous use below is qualified with
// `Markdown.`.

/// One block of a rendered markdown answer, in display order.
public struct MarkdownBlock: Equatable, Sendable {
  public enum Kind: Equatable, Sendable {
    /// `text` is the plain text (anchors, copy, the heading path); `runs` keep the inline
    /// styles, as a paragraph's do.
    case heading(level: Int, text: String, runs: [Run])
    case paragraph(runs: [Run])
    case bulletList(items: [Item])
    case numberedList(items: [Item])

    /// One list item: its leading runs (the item's own text, in order) and the nested
    /// lists under it, in display order — a second-level list under the item.
    public struct Item: Equatable, Sendable {
      public var runs: [Run]
      public var nested: [MarkdownBlock]
      /// A task list item's state, `nil` for a plain item. A bullet list draws its mark
      /// in place of the bullet; a numbered one keeps its number and leads the text with
      /// the mark.
      public var task: TaskState?

      /// The older two-state view of `task`: `true` only for a done item, `false` for any
      /// other task item, `nil` for a plain item. Setting it sets `task` to `.done` or
      /// `.open`.
      public var checked: Bool? {
        get { task.map { $0 == .done } }
        set { task = newValue.map { $0 ? TaskState.done : TaskState.open } }
      }

      /// `task` wins over `checked` when both are given.
      public init(
        runs: [Run], nested: [MarkdownBlock] = [], checked: Bool? = nil, task: TaskState? = nil
      ) {
        self.runs = runs
        self.nested = nested
        self.task = task ?? checked.map { $0 ? TaskState.done : TaskState.open }
      }
    }

    /// A task list item's state, from its marker: `[ ]` open, `[x]` done, `[-]` or `[~]`
    /// cancelled, `[/]` or `[>]` in progress. Any other marker is not a task: the item
    /// keeps it as written.
    public enum TaskState: Equatable, Sendable {
      case open
      case done
      case cancelled
      case inProgress

      /// The state a marker character stands for (`x` or `X` too), nil for an unknown one.
      public init?(marker: Character) {
        switch marker {
        case " ": self = .open
        case "x", "X": self = .done
        case "-", "~": self = .cancelled
        case "/", ">": self = .inProgress
        default: return nil
        }
      }

      /// The character written between the brackets in Markdown (`x` for done, `-` for
      /// cancelled, `/` for in progress): what a copy of the item should say.
      public var marker: Character {
        switch self {
        case .open: " "
        case .done: "x"
        case .cancelled: "-"
        case .inProgress: "/"
        }
      }

      /// What VoiceOver says for the state, in place of the glyph it is drawn with.
      public var spoken: String {
        switch self {
        case .open: "to do"
        case .done: "done"
        case .cancelled: "cancelled"
        case .inProgress: "in progress"
        }
      }

      /// Whether the item's text is drawn struck through and dimmed.
      public var isFinished: Bool { self == .done || self == .cancelled }
    }
    case quote(runs: [Run])
    case code(language: String?, code: String)
    /// A GFM table: header rows, alignment per column, body rows. Ragged rows are
    /// padded to the header's width at parse time.
    case table(
      header: [[Run]], alignments: [Alignment], rows: [[[Run]]]
    )
    /// A picture on a line of its own: its source as the document wrote it, and its
    /// alt text. Only a document has them (`MarkdownBlocks.parseDocument`): in a
    /// transcript an image is its alt text, linked.
    case image(source: String, alt: String)
    /// A rule between blocks. Only a document has them: a transcript drops them.
    case rule
  }

  /// A column's alignment in a GFM table (`:---`, `:---:`, `---:`).
  public enum Alignment: Equatable, Sendable {
    case leading
    case center
    case trailing
  }

  /// Inline content: styled text segments in reading order.
  public struct Run: Equatable, Sendable {
    public var text: String
    public var bold = false
    public var italic = false
    public var strikethrough = false
    public var inlineCode = false
    public var linkDestination: String?

    public init(
      text: String, bold: Bool = false, italic: Bool = false, strikethrough: Bool = false,
      inlineCode: Bool = false, linkDestination: String? = nil
    ) {
      self.text = text
      self.bold = bold
      self.italic = italic
      self.strikethrough = strikethrough
      self.inlineCode = inlineCode
      self.linkDestination = linkDestination
    }
  }

  public var kind: Kind

  public init(kind: Kind) { self.kind = kind }
}

/// Renders a markdown string into display blocks — the app's own view of the
/// CommonMark AST (`swift-markdown`, cmark-based): only the constructs MICA's answers
/// actually use, flattened to what a transcript line can draw. Unknown constructs
/// degrade to their text.
public enum MarkdownBlocks {
  /// The Markdown module also exports a `Run` typealias; ours wins by qualifying.
  typealias Run = MarkdownBlock.Run

  public static func parse(_ markdown: String) -> [MarkdownBlock] {
    var blocks: [MarkdownBlock] = []
    for child in Document(parsing: markdown).children {
      blocks.append(contentsOf: block(child))
    }
    return blocks
  }

  static func block(_ markup: any Markup) -> [MarkdownBlock] {
    switch markup {
    case let heading as Heading:
      return [
        .init(
          kind: .heading(
            level: heading.level, text: plainText(heading),
            runs: MarkdownAutolink.link(inlineRuns(of: heading))))
      ]
    case let paragraph as Paragraph:
      return [.init(kind: .paragraph(runs: MarkdownAutolink.link(inlineRuns(of: paragraph))))]
    case let list as UnorderedList:
      return [.init(kind: .bulletList(items: list.listItems.map(listItem)))]
    case let list as OrderedList:
      return [.init(kind: .numberedList(items: list.listItems.map(listItem)))]
    case let quote as BlockQuote:
      return [.init(kind: .quote(runs: runs(of: quote)))]
    case let code as CodeBlock:
      return [.init(kind: .code(language: code.language, code: code.code))]
    case is ThematicBreak:
      return []  // a rule between blocks adds nothing in a transcript
    case let html as HTMLBlock:
      // MICA shouldn't send raw HTML; show the source rather than swallow it.
      return [
        .init(
          kind: .code(
            language: nil,
            code: html.rawHTML.trimmingCharacters(in: .whitespacesAndNewlines)
          )
        )
      ]
    case let table as Markdown.Table:
      return [.init(kind: tableBlock(table))]
    default:
      // Anything unmodelled (footnotes, definitions…): its text as a paragraph.
      let text = plainText(markup)
      return text.isEmpty ? [] : [.init(kind: .paragraph(runs: [.init(text: text)]))]
    }
  }

  private static func tableBlock(_ table: Markdown.Table) -> MarkdownBlock.Kind {
    var alignments = table.columnAlignments.map { alignment -> MarkdownBlock.Alignment in
      switch alignment {
      case .center: .center
      case .right: .trailing
      case .left, nil: .leading
      }
    }
    let width = table.maxColumnCount
    alignments.append(
      contentsOf: Array(repeating: .leading, count: max(0, width - alignments.count))
    )
    let rows = table.body.rows.map { row in
      padded(row.cells.map(cellRuns), to: width)
    }
    return .table(
      header: padded(table.head.cells.map(cellRuns), to: width),
      alignments: alignments,
      rows: Array(rows)
    )
  }

  /// Pads a row's cells to the table's width (GFM rows may be ragged).
  private static func padded(_ cells: [[Run]], to width: Int) -> [[Run]] {
    cells + Array(repeating: [Run(text: "")], count: max(0, width - cells.count))
  }

  /// A cell's inline runs (cell content is inline-only in the AST).
  private static func cellRuns(_ cell: Markdown.Table.Cell) -> [Run] {
    MarkdownAutolink.link(cell.inlineChildren.flatMap(inlineRuns(of:)))
  }

  /// A list item: its first paragraph's runs, then any nested lists under it (a
  /// second-level list), parsed as blocks in order.
  private static func listItem(_ item: ListItem) -> MarkdownBlock.Kind.Item {
    let paragraph = item.child(at: 0) as? Paragraph
    let runs = MarkdownAutolink.link(paragraph.map(inlineRuns(of:)) ?? inlineRuns(of: item))
    let nested = item.children.dropFirst().flatMap(block)
    // A GFM task list item (`[ ]`, `[x]`): its box, drawn by the list in place of the bullet.
    if let checkbox = item.checkbox {
      return .init(runs: runs, nested: nested, task: checkbox == .checked ? .done : .open)
    }
    // The extra marks cmark leaves as text at the start of the item (`[-]`, `[~]`, `[/]`,
    // `[>]`): the mark is taken off the text, any other stays as written.
    if let (state, rest) = taskMark(in: runs) {
      return .init(runs: rest, nested: nested, task: state)
    }
    return .init(runs: runs, nested: nested)
  }

  /// A leading `[c]` plus one space (or the end of the text) in an item's runs, with the
  /// mark and the space taken off. The mark may be spread over several text runs.
  static func taskMark(in runs: [Run]) -> (MarkdownBlock.Kind.TaskState, [Run])? {
    let lead = runs.prefix { !$0.inlineCode && $0.linkDestination == nil }
    let text = Array(lead.map(\.text).joined())
    guard text.count >= 3, text[0] == "[", text[2] == "]",
      let state = MarkdownBlock.Kind.TaskState(marker: text[1]),
      text.count == 3 || text[3] == " "
    else { return nil }
    var toDrop = text.count == 3 ? 3 : 4
    var rest: [Run] = []
    for run in runs {
      if toDrop == 0 {
        rest.append(run)
        continue
      }
      let length = run.text.count
      if length <= toDrop {
        toDrop -= length
        continue
      }
      var kept = run
      kept.text = String(run.text.dropFirst(toDrop))
      toDrop = 0
      rest.append(kept)
    }
    return (state, rest)
  }

  /// Inline runs of a block or list item: one unwrapped child paragraph's inlines, or
  /// everything (a quote, or a list item whose first child isn't a paragraph).
  private static func runs(of markup: any Markup) -> [Run] {
    if let item = markup as? ListItem, let paragraph = item.child(at: 0) as? Paragraph {
      return MarkdownAutolink.link(inlineRuns(of: paragraph))
    }
    return MarkdownAutolink.link(inlineRuns(of: markup))
  }

  /// Flattens a container's content in reading order; block children start new runs
  /// separated by a newline (a list inside a quote, a heading inside an aside…).
  static func inlineRuns(of markup: any Markup) -> [Run] {
    switch markup {
    case let text as Markdown.Text:
      return text.string.isEmpty ? [] : [Run(text: text.string)]
    case let strong as Strong:
      return wrap(strong) { $0.bold = true }
    case let emphasis as Emphasis:
      return wrap(emphasis) { $0.italic = true }
    case let strike as Strikethrough:
      return wrap(strike) { $0.strikethrough = true }
    case let code as InlineCode:
      return [Run(text: code.code, inlineCode: true)]
    case let link as Markdown.Link:
      let destination = link.destination
      return link.children.flatMap(inlineRuns).map { run in
        var linked = run
        linked.linkDestination = destination
        return linked
      }
    case let soft as SoftBreak:
      _ = soft
      return [Run(text: " ")]
    case let hard as LineBreak:
      _ = hard
      return [Run(text: "\n")]
    case let image as Markdown.Image:
      // No image display in transcripts: the alt text stands in, linked if it had a URL.
      let alt = image.children.flatMap(inlineRuns).map(\.text).joined()
      return alt.isEmpty ? [] : [Run(text: alt, linkDestination: image.source)]
    default:
      if markup.childCount == 0 {
        let text = markup.format()
        return text.isEmpty ? [] : [Run(text: text)]
      }
      var collected: [Run] = []
      for child in markup.children {
        if !collected.isEmpty, isBlockLevel(child) { collected.append(Run(text: "\n")) }
        collected.append(contentsOf: inlineRuns(of: child))
      }
      return collected
    }
  }

  private static func isBlockLevel(_ markup: any Markup) -> Bool {
    switch markup {
    case is Paragraph, is Heading, is UnorderedList, is OrderedList, is BlockQuote, is CodeBlock:
      true
    default: false
    }
  }

  /// Flattens a styled container's children, applying `style` to every run within.
  private static func wrap(_ markup: any Markup, style: (inout Run) -> Void) -> [Run] {
    markup.children.flatMap(inlineRuns).map { run in
      var styled = run
      style(&styled)
      return styled
    }
  }

  /// A container's text with its styling dropped. Inline code keeps its text (a heading
  /// "What `LinkedText` does" lost it: 19 Nov survey) and a break reads as a space.
  static func plainText(_ markup: any Markup) -> String {
    switch markup {
    case let text as Markdown.Text: return text.string
    case let code as InlineCode: return code.code
    case is SoftBreak, is LineBreak: return " "
    default: return markup.children.map(plainText).joined()
    }
  }
}
