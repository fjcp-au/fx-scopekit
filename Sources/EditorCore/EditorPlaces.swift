import Foundation

/// A place in a file (v1.96.0): a line, maybe a column on it, or a span of lines. Lines and
/// columns count from 1, as people say them; columns count tabs to the next 4-column stop.
public struct EditorPlace: Equatable, Sendable {
  public var line: Int
  public var column: Int?
  /// The last line of a span (`#L42-L50`).
  public var endLine: Int?

  public init(line: Int, column: Int? = nil, endLine: Int? = nil) {
    self.line = line
    self.column = column
    self.endLine = endLine
  }
}

/// Places in text, worked out on the text alone (fx-agents-arch's
/// `docs/editor-sessions-design.md`, "Scope: an editing environment"): ⌘J's `42` and
/// `42:17`, a link's `path:42`, `path:42:17`, `path#L42` and `path#L42-L50`, where each
/// lands, and the header's position. Offsets are UTF-16, as the text view's.
public enum EditorPlaces {
  // MARK: - Reading places

  /// ⌘J's entry: `42` or `42:17` (spaces allowed around the parts); nil otherwise.
  public static func parseJump(_ entry: String) -> EditorPlace? {
    let parts = entry.split(separator: ":", omittingEmptySubsequences: false)
      .map { $0.trimmingCharacters(in: .whitespaces) }
    guard (1...2).contains(parts.count), let line = Int(parts[0]), line >= 1 else { return nil }
    guard parts.count == 2 else { return EditorPlace(line: line) }
    guard let column = Int(parts[1]), column >= 1 else { return nil }
    return EditorPlace(line: line, column: column)
  }

  /// A link split into its file and its place: `path:42`, `path:42:17`, `path#L42`,
  /// `path#L42-L50` (GitHub's spelling); a link with none is all path.
  public static func split(link: String) -> (path: String, place: EditorPlace?) {
    if let hash = link.lastIndex(of: "#") {
      let path = String(link[..<hash])
      let fragment = link[link.index(after: hash)...]
      if let place = githubPlace(String(fragment)) { return (path, place) }
      return (path, nil)
    }
    // `path:42:17`, then `path:42`: trailing numbers only, so a Windows-ish `C:` or a
    // URL's scheme is never taken for a line.
    let parts = link.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
    if parts.count >= 3, let line = Int(parts[parts.count - 2]), let column = Int(parts[parts.count - 1]),
      line >= 1, column >= 1, !parts[0..<(parts.count - 2)].joined(separator: ":").isEmpty
    {
      return (parts[0..<(parts.count - 2)].joined(separator: ":"), EditorPlace(line: line, column: column))
    }
    if parts.count >= 2, let line = Int(parts[parts.count - 1]), line >= 1,
      !parts[0..<(parts.count - 1)].joined(separator: ":").isEmpty
    {
      return (parts[0..<(parts.count - 1)].joined(separator: ":"), EditorPlace(line: line))
    }
    return (link, nil)
  }

  /// `L42` or `L42-L50` (the second `L` optional).
  private static func githubPlace(_ fragment: String) -> EditorPlace? {
    guard fragment.hasPrefix("L") else { return nil }
    let ends = fragment.dropFirst().split(separator: "-", omittingEmptySubsequences: false)
    guard (1...2).contains(ends.count), let line = Int(ends[0]), line >= 1 else { return nil }
    guard ends.count == 2 else { return EditorPlace(line: line) }
    let end = ends[1].hasPrefix("L") ? ends[1].dropFirst() : ends[1]
    guard let last = Int(end), last >= line else { return nil }
    return EditorPlace(line: line, endLine: last)
  }

  // MARK: - Lines

  /// Where each line starts: 0, then after every line break (`\n`, `\r\n`, `\r`).
  public static func lineStarts(_ text: NSString) -> [Int] {
    var starts = [0]
    var at = 0
    let length = text.length
    while at < length {
      let c = text.character(at: at)
      if c == 10 {
        starts.append(at + 1)
      } else if c == 13 {
        if at + 1 < length, text.character(at: at + 1) == 10 { at += 1 }
        starts.append(at + 1)
      }
      at += 1
    }
    return starts
  }

  /// The line (from 1) holding `offset`.
  public static func lineNumber(_ text: NSString, at offset: Int) -> Int {
    var line = 1
    var at = 0
    let end = min(offset, text.length)
    while at < end {
      let c = text.character(at: at)
      if c == 10 {
        line += 1
      } else if c == 13 {
        if at + 1 < text.length, text.character(at: at + 1) == 10 {
          at += 1
          if at >= end { break }
        }
        line += 1
      }
      at += 1
    }
    return line
  }

  /// Line `number`'s text, without its break; the last line for a number past it.
  public static func lineRange(_ text: NSString, number: Int, starts: [Int]) -> NSRange {
    let index = min(max(number, 1), starts.count) - 1
    let start = starts[index]
    var end = index + 1 < starts.count ? starts[index + 1] : text.length
    while end > start, [10, 13].contains(text.character(at: end - 1)) { end -= 1 }
    return NSRange(location: start, length: end - start)
  }

  /// The offset of `column` (from 1) on `line`, tabs reaching the next 4-column stop; the
  /// line's end when it's shorter.
  public static func offset(_ text: NSString, column: Int, in line: NSRange) -> Int {
    var visual = 0
    var at = line.location
    let target = max(column, 1) - 1
    while at < NSMaxRange(line), visual < target {
      let next =
        text.character(at: at) == 9
        ? (visual / EditorTextEdits.tabWidth + 1) * EditorTextEdits.tabWidth : visual + 1
      if next > target { break }
      visual = next
      at += 1
    }
    return at
  }

  /// Where a place lands: what to select (the caret at the line's start or the column,
  /// or a span's whole lines) and the lines to flash. Lines past the end go to the last.
  public static func landing(_ place: EditorPlace, in text: NSString) -> (select: NSRange, flash: NSRange) {
    let starts = lineStarts(text)
    let first = lineRange(text, number: place.line, starts: starts)
    if let endLine = place.endLine {
      let last = lineRange(text, number: endLine, starts: starts)
      let span = NSRange(location: first.location, length: NSMaxRange(last) - first.location)
      return (span, span)
    }
    let caret = place.column.map { offset(text, column: $0, in: first) } ?? first.location
    return (NSRange(location: caret, length: 0), first)
  }

  // MARK: - The header's position

  /// Where the caret is, and what's selected, for the header.
  public struct Position: Equatable {
    /// The caret's line and column, from 1 (the selection's start).
    public var line: Int
    public var column: Int
    /// The caret's offset from the start, in UTF-16 units, from 0.
    public var offset: Int
    /// The selection's length, in UTF-16 units, and the lines it touches (0 for none).
    public var selected: Int
    public var selectedLines: Int

    public init(line: Int, column: Int, offset: Int, selected: Int, selectedLines: Int) {
      self.line = line
      self.column = column
      self.offset = offset
      self.selected = selected
      self.selectedLines = selectedLines
    }

    /// "Ln 42, Col 17 · 1234", with "12 selected, 2 lines" when something is.
    public var text: String {
      var words = "Ln \(line), Col \(column) · \(offset)"
      if selected > 0 {
        words += " · \(selected) selected"
        if selectedLines > 1 { words += ", \(selectedLines) lines" }
      }
      return words
    }
  }

  public static func position(_ text: NSString, selection: NSRange) -> Position {
    let location = min(selection.location, text.length)
    let line = lineNumber(text, at: location)
    let column = EditorTextEdits.column(text, at: location) + 1
    var lines = 0
    if selection.length > 0 {
      let end = min(NSMaxRange(selection), text.length)
      lines = lineNumber(text, at: end) - line + 1
      // A selection reaching only the start of a line doesn't take that line.
      if end > location, [10, 13].contains(text.character(at: end - 1)) { lines -= 1 }
    }
    return Position(
      line: line, column: column, offset: location, selected: selection.length,
      selectedLines: max(lines, selection.length > 0 ? 1 : 0))
  }
}
