import MacsShared
import MacsSharedCore
import SwiftUI

// The answer's markdown, drawn once for both apps in the transcript style: one body size,
// headings by weight, code and quotes and tables on the one block fill, one indent step
// and one gap. It replaces each app's private `AnswerBlocks` family (the "E split" of
// scopekit 2.0.0, which let the two drift); the apps keep their markdown *document*
// viewer, which draws pictures and has its own chrome.

/// One styled stretch of text and the URL it links to, if it does.
public struct TranscriptRunSegment {
  public var text: AttributedString
  public var link: URL?

  public init(text: AttributedString, link: URL?) {
    self.text = text
    self.link = link
  }
}

/// How an app draws a paragraph's styled segments; unset, they are one plain `Text`.
/// macs sets its `LinkedText` here, which adds the pointing-hand cursor over a link.
public struct TranscriptRunRenderer {
  public var render: @MainActor ([TranscriptRunSegment]) -> AnyView

  public init(render: @escaping @MainActor ([TranscriptRunSegment]) -> AnyView) {
    self.render = render
  }
}

private struct TranscriptRunRendererKey: EnvironmentKey {
  static var defaultValue: TranscriptRunRenderer? { nil }
}

extension EnvironmentValues {
  /// How inline runs are drawn (see `TranscriptRunRenderer`); nil draws plain `Text`.
  public var transcriptRunRenderer: TranscriptRunRenderer? {
    get { self[TranscriptRunRendererKey.self] }
    set { self[TranscriptRunRendererKey.self] = newValue }
  }
}

/// The answer's markdown: each parsed block in its natural view, in the transcript style.
/// An app that wants something on each block (a context menu that copies it) uses
/// `TranscriptMarkdownBlocks`, which is this view with a hook per block.
public struct TranscriptMarkdownView: View {
  public var markdown: String

  public init(markdown: String) { self.markdown = markdown }

  public var body: some View {
    TranscriptMarkdownBlocks(markdown: markdown) { _, view in view }
  }
}

/// The answer's markdown as `TranscriptMarkdownView` draws it (the stack, the gap between
/// blocks, the body font, the full width), with `block` applied to each top-level block's
/// view: it is given the parsed block, so it can tell what the block is and what text it
/// holds, and the block's view to add to (a `contextMenu`, say). A block inside a quote or
/// a list item is drawn by its parent and is not passed. The closure's result type is a
/// generic parameter, so each block costs no `AnyView`, and nothing is laid out twice.
///
///     TranscriptMarkdownBlocks(markdown: answer) { block, view in
///       view.contextMenu { Button("Copy") { copy(block) } }
///     }
public struct TranscriptMarkdownBlocks<Block: View>: View {
  public var markdown: String
  private let block: @MainActor (MarkdownBlock, TranscriptBlockView) -> Block
  @Environment(\.transcriptStyle) private var style

  public init(
    markdown: String,
    @ViewBuilder block: @escaping @MainActor (MarkdownBlock, TranscriptBlockView) -> Block
  ) {
    self.markdown = markdown
    self.block = block
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: TranscriptStyle.innerGap) {
      ForEach(Array(MarkdownBlocks.parse(markdown).enumerated()), id: \.offset) { _, parsed in
        block(parsed, TranscriptBlockView(block: parsed))
      }
    }
    .font(style.body)
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// One markdown block, mapped to its view.
public struct TranscriptBlockView: View {
  public var block: MarkdownBlock
  @Environment(\.transcriptStyle) private var style

  public init(block: MarkdownBlock) { self.block = block }

  public var body: some View {
    switch block.kind {
    case .heading(let level, _, let runs):
      TranscriptRunView(runs: runs, weight: TranscriptStyle.headingFontWeight(level: level))
        .font(style.heading(level: level))
    case .paragraph(let runs):
      TranscriptRunView(runs: runs)
    case .bulletList(let items):
      TranscriptListView(rows: Self.bulleted(items))
    case .numberedList(let items):
      TranscriptListView(rows: Self.numbered(items))
    case .quote(let runs):
      TranscriptRunView(runs: runs).transcriptBlock()
    case .table(let header, let alignments, let rows):
      TranscriptTableView(header: header, alignments: alignments, rows: rows)
    case .code(let language, let code):
      TranscriptCodeBlockView(language: language, code: code)
    case .image(let source, let alt):
      // Drawn as a picture only by an app's document viewer, which can ask for it.
      TranscriptRunView(runs: [.init(text: alt.isEmpty ? source : alt, linkDestination: source)])
    case .rule:
      Color.transcriptHairline.frame(height: 1)
    }
  }

  /// A bullet item's marker: its task mark when it has one, else the bullet.
  nonisolated public static func bulletMarker(_ item: MarkdownBlock.Kind.Item) -> String {
    item.task.map(taskMark) ?? "•"
  }

  /// Bulleted rows: each item's marker (its task mark when it has one, else the bullet) and
  /// the item with a finished task's text struck through. An app that lays a list out itself
  /// takes its rows from here, so it draws the states as this view does.
  nonisolated public static func bulleted(
    _ items: [MarkdownBlock.Kind.Item]
  ) -> [(marker: String, item: MarkdownBlock.Kind.Item)] {
    items.map { (marker: bulletMarker($0), item: struck($0)) }
  }

  /// The mark a task state is drawn with: a box empty, ticked or crossed, and a half-full
  /// circle for the one under way.
  nonisolated public static func taskMark(_ task: MarkdownBlock.Kind.TaskState) -> String {
    switch task {
    case .open: "☐"
    case .done: "☑"
    case .cancelled: "☒"
    case .inProgress: "◐"
    }
  }

  /// What VoiceOver says for a row's marker: the state in words for a task bullet (its mark
  /// is the marker), the number then the state for a numbered task (its mark leads the text),
  /// and the marker as drawn for a plain item.
  nonisolated public static func markerLabel(marker: String, task: MarkdownBlock.Kind.TaskState?)
    -> String
  {
    guard let task else { return marker }
    return marker == taskMark(task) ? task.spoken : "\(marker) \(task.spoken)"
  }

  /// The tone a task's mark is drawn in: the accent for the one in progress, else the quiet
  /// grey the bullets use.
  nonisolated public static func taskTone(_ task: MarkdownBlock.Kind.TaskState?) -> TranscriptStyle.Tone {
    task == .inProgress ? .accent : .secondary
  }

  /// The tone of a row's marker: `taskTone` when the marker is the task's mark (a bullet
  /// row), the quiet grey when it is a number (the mark is then a run in the text, which
  /// keeps the text's colour, so the number is not coloured against it).
  nonisolated public static func markerTone(
    marker: String, task: MarkdownBlock.Kind.TaskState?
  ) -> TranscriptStyle.Tone {
    guard let task, marker == taskMark(task) else { return .secondary }
    return taskTone(task)
  }

  /// The item with its text struck through when its task is finished (done or cancelled).
  nonisolated public static func struck(_ item: MarkdownBlock.Kind.Item) -> MarkdownBlock.Kind.Item {
    guard item.task?.isFinished == true else { return item }
    var item = item
    item.runs = item.runs.map {
      var run = $0
      run.strikethrough = true
      return run
    }
    return item
  }

  /// Numbered rows: the number as the marker, a task mark leading the text.
  nonisolated public static func numbered(
    _ items: [MarkdownBlock.Kind.Item]
  ) -> [(marker: String, item: MarkdownBlock.Kind.Item)] {
    items.enumerated().map { index, item in
      var item = struck(item)
      if let task = item.task {
        item.runs.insert(.init(text: taskMark(task) + " "), at: 0)
      }
      return (marker: "\(index + 1).", item: item)
    }
  }
}

/// A list: a marker column one indent step wide, the text beside it, a nested list under
/// an item indented one more step.
struct TranscriptListView: View {
  let rows: [(marker: String, item: MarkdownBlock.Kind.Item)]

  var body: some View {
    VStack(alignment: .leading, spacing: TranscriptStyle.innerGap) {
      ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
        VStack(alignment: .leading, spacing: TranscriptStyle.innerGap) {
          HStack(alignment: .firstTextBaseline, spacing: TranscriptStyle.railGap) {
            Text(row.marker)
              .foregroundStyle(
                TranscriptBlockView.markerTone(marker: row.marker, task: row.item.task).color)
              .accessibilityLabel(
                TranscriptBlockView.markerLabel(marker: row.marker, task: row.item.task))
              .frame(width: TranscriptStyle.indent, alignment: .trailing)
            if row.item.task?.isFinished == true {
              // Done and cancelled items are dimmed as well as struck through.
              TranscriptRunView(runs: row.item.runs)
                .foregroundStyle(TranscriptStyle.Tone.secondary.color)
            } else {
              TranscriptRunView(runs: row.item.runs)
            }
          }
          ForEach(Array(row.item.nested.enumerated()), id: \.offset) { _, nested in
            TranscriptBlockView(block: nested).padding(.leading, TranscriptStyle.indent)
          }
        }
      }
    }
  }
}

/// Inline runs to text: each run's markdown styles become text attributes. A link wears
/// the accent and opens on a click; there is no underline (it ran on across wraps and
/// spaces), the colour alone says "link".
public struct TranscriptRunView: View {
  public var runs: [MarkdownBlock.Run]
  /// The size of bold, italic and code runs; nil is the body size.
  public var size: Double?
  /// The weight of the surrounding text (a heading's); bold and italic runs keep it.
  public var weight: Font.Weight?
  @Environment(\.transcriptStyle) private var style
  @Environment(\.transcriptRunRenderer) private var renderer

  public init(runs: [MarkdownBlock.Run], size: Double? = nil, weight: Font.Weight? = nil) {
    self.runs = runs
    self.size = size
    self.weight = weight
  }

  public var body: some View {
    let segments = Self.segments(runs, style: style, size: size, weight: weight)
    if let renderer {
      renderer.render(segments).multilineTextAlignment(.leading)
    } else {
      segments.reduce(Text("")) { $0 + Text($1.text) }.multilineTextAlignment(.leading)
    }
  }

  /// Each run, styled at `size` (the body size unless a table or the like asks smaller).
  public static func segments(
    _ runs: [MarkdownBlock.Run], style: TranscriptStyle, size: Double? = nil,
    weight: Font.Weight? = nil
  ) -> [TranscriptRunSegment] {
    runs.map {
      TranscriptRunSegment(
        text: styled($0, size: size ?? style.bodySize, weight: weight),
        link: $0.linkDestination.flatMap { URL(string: $0) })
    }
  }

  private static func styled(
    _ run: MarkdownBlock.Run, size: Double, weight: Font.Weight? = nil
  ) -> AttributedString {
    var text = AttributedString(run.text)
    if run.inlineCode {
      text.font = .system(size: size, weight: weight ?? .regular, design: .monospaced)
    } else if run.bold || run.italic {
      var font = Font.system(size: size, weight: weight ?? .regular)
      if run.bold { font = font.bold() }
      if run.italic { font = font.italic() }
      text.font = font
    }
    if run.strikethrough { text.strikethroughStyle = .single }
    if let destination = run.linkDestination {
      text.link = URL(string: destination)
      text.foregroundColor = .standardBlue
    }
    return text
  }
}

/// A fenced code block: monospaced on the block fill, the language labelled when known.
public struct TranscriptCodeBlockView: View {
  public var language: String?
  public var code: String
  @Environment(\.transcriptStyle) private var style

  public init(language: String?, code: String) {
    self.language = language
    self.code = code
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: TranscriptStyle.innerGap) {
      if let language {
        Text(language).font(style.secondary).foregroundStyle(TranscriptStyle.Tone.secondary.color)
      }
      Text(code.hasSuffix("\n") ? String(code.dropLast()) : code)
        .font(style.secondaryMono)
        .transcriptTextSelection()
    }
    .transcriptBlock()
  }
}

/// A GFM table: the header in semibold, hairline rules between rows, on the block fill,
/// each column aligned per the table's alignment row. Columns share the width by
/// `TranscriptTable.columnWidths`, so a narrow table wraps at word boundaries; when even
/// the longest words do not fit, it scrolls sideways.
public struct TranscriptTableView: View {
  public var header: [[MarkdownBlock.Run]]
  public var alignments: [MarkdownBlock.Alignment]
  public var rows: [[[MarkdownBlock.Run]]]
  @Environment(\.transcriptStyle) private var style
  @State private var available: CGFloat = 0

  public init(
    header: [[MarkdownBlock.Run]], alignments: [MarkdownBlock.Alignment],
    rows: [[[MarkdownBlock.Run]]]
  ) {
    self.header = header
    self.alignments = alignments
    self.rows = rows
  }

  private var allRows: [[[MarkdownBlock.Run]]] { [header] + rows }
  private var columnCount: Int { allRows.map(\.count).max() ?? 0 }

  public var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      TranscriptTableLayout(
        texts: allRows.map { $0.map { $0.map(\.text).joined() } },
        columnCount: columnCount, fontSize: style.secondarySize, available: Double(available)
      ) {
        ForEach(Array(allRows.enumerated()), id: \.offset) { rowIndex, row in
          ForEach(0..<columnCount, id: \.self) { column in
            TranscriptRunView(runs: column < row.count ? row[column] : [], size: style.secondarySize)
              .font(rowIndex == 0 ? .system(size: style.secondarySize, weight: .semibold) : style.secondary)
              .padding(.horizontal, Self.cellPadding)
              .padding(.vertical, Self.cellPadding / 2)
              .frame(maxWidth: .infinity, alignment: Self.alignment(column, in: alignments))
          }
        }
        ForEach(0..<max(0, allRows.count - 1), id: \.self) { _ in
          Color.transcriptHairline.frame(height: 1)
        }
      }
    }
    .scrollBounceBehavior(.basedOnSize)
    .background(Color.transcriptBlockFill, in: .rect(cornerRadius: TranscriptStyle.cornerRadius))
    .clipShape(.rect(cornerRadius: TranscriptStyle.cornerRadius))
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { available = $0 }
  }

  nonisolated static let cellPadding = TranscriptStyle.blockPadding

  private static func alignment(_ column: Int, in alignments: [MarkdownBlock.Alignment]) -> Alignment {
    switch column < alignments.count ? alignments[column] : .leading {
    case .leading: .leading
    case .center: .center
    case .trailing: .trailing
    }
  }
}

/// The table's layout: cells row-major (`columnCount` per row), then one hairline per gap
/// between rows. Column widths come from `TranscriptTable.columnWidths`; each row is as
/// tall as its tallest cell.
struct TranscriptTableLayout: Layout {
  let texts: [[String]]
  let columnCount: Int
  let fontSize: Double
  let available: Double

  private var widths: TranscriptTable.Widths {
    TranscriptTable.columnWidths(
      rows: texts, available: available,
      charWidth: TranscriptTable.charWidth(fontSize: fontSize),
      cellPadding: TranscriptTableView.cellPadding,
      headerWeight: TranscriptTable.semiboldWeight)
  }

  private func rowHeights(_ subviews: Subviews, widths: [Double]) -> [Double] {
    guard columnCount > 0, subviews.count >= texts.count * columnCount else { return [] }
    return (0..<texts.count).map { row in
      (0..<columnCount).map { column in
        subviews[row * columnCount + column]
          .sizeThatFits(ProposedViewSize(width: widths[column], height: nil)).height
      }.max() ?? 0
    }
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard columnCount > 0, !subviews.isEmpty else { return .zero }
    let widths = widths.widths
    let heights = rowHeights(subviews, widths: widths)
    return CGSize(width: widths.reduce(0, +), height: heights.reduce(0, +) + Double(max(0, heights.count - 1)))
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    guard columnCount > 0, !subviews.isEmpty else { return }
    let widths = widths.widths
    let heights = rowHeights(subviews, widths: widths)
    let total = widths.reduce(0, +)
    var y = bounds.minY
    for (row, height) in heights.enumerated() {
      var x = bounds.minX
      for column in 0..<columnCount {
        subviews[row * columnCount + column].place(
          at: CGPoint(x: x, y: y), anchor: .topLeading,
          proposal: ProposedViewSize(width: widths[column], height: height))
        x += widths[column]
      }
      y += height
      if row < heights.count - 1 {
        subviews[heights.count * columnCount + row].place(
          at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading,
          proposal: ProposedViewSize(width: total, height: 1))
        y += 1
      }
    }
  }
}
