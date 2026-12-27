import Foundation

/// The muscle memory of text (v1.94.0, the user's hand checks of 13 Nov; fx-agents-arch's
/// `docs/editor-sessions-design.md`, "Scope: an editing environment"), worked out on the
/// text alone so it can be tested without a view: each key's edit, as one replacement and
/// the selection after it. Offsets are UTF-16, as the text view's; tab stops every 4 columns.
public enum EditorTextEdits {
  public static let tabWidth = 4
  public static let indentUnit = String(repeating: " ", count: tabWidth)

  /// One key's change: replace `range` with `text`, then select `selection`.
  public struct Edit: Equatable {
    public var range: NSRange
    public var text: String
    public var selection: NSRange

    public init(range: NSRange, text: String, selection: NSRange) {
      self.range = range
      self.text = text
      self.selection = selection
    }
  }

  // MARK: - Lines and columns

  /// The line holding `offset`, its line break included.
  public static func line(_ text: NSString, at offset: Int) -> NSRange {
    text.lineRange(for: NSRange(location: min(offset, text.length), length: 0))
  }

  /// How many spaces and tabs the line starting at `start` begins with.
  public static func indentLength(_ text: NSString, lineStart start: Int) -> Int {
    var at = start
    while at < text.length, isBlank(text.character(at: at)) { at += 1 }
    return at - start
  }

  /// The column of `offset`, tabs reaching the next 4-column stop.
  public static func column(_ text: NSString, at offset: Int) -> Int {
    let start = line(text, at: offset).location
    var column = 0
    for at in start..<min(offset, text.length) {
      column = text.character(at: at) == tab ? (column / tabWidth + 1) * tabWidth : column + 1
    }
    return column
  }

  /// The lines a selection touches: every line it covers, but not a line it only reaches
  /// the start of; the caret's line when it's empty.
  public static func touchedLines(_ text: NSString, _ selection: NSRange) -> [NSRange] {
    var lines: [NSRange] = []
    var at = line(text, at: selection.location).location
    let end = NSMaxRange(selection)
    repeat {
      let range = line(text, at: at)
      lines.append(range)
      at = NSMaxRange(range)
    } while at < end && at < text.length
    return lines
  }

  // MARK: - Indenting

  /// Tab and ⌘]: a selection's lines each gain a level (an empty line is left alone);
  /// with nothing selected, Tab adds spaces to the next stop instead (`tab`).
  public static func indent(_ text: NSString, _ selection: NSRange) -> Edit {
    let lines = touchedLines(text, selection)
    let changes = lines.map { line -> (start: Int, delta: Int) in
      let isEmpty = line.length == 0 || isBreak(text.character(at: line.location))
      return (line.location, isEmpty ? 0 : tabWidth)
    }
    return shifted(text, selection, lines: lines, changes: changes) { line, change in
      change.delta > 0 ? indentUnit + line : line
    }
  }

  /// ⇧Tab and ⌘[: every line a selection touches (or the caret's line) loses a level: a
  /// leading tab, or the spaces back to the previous stop.
  public static func outdent(_ text: NSString, _ selection: NSRange) -> Edit {
    let lines = touchedLines(text, selection)
    let changes = lines.map { line -> (start: Int, delta: Int) in
      guard line.length > 0 else { return (line.location, 0) }
      if text.character(at: line.location) == tab { return (line.location, -1) }
      var spaces = 0
      while spaces < line.length, text.character(at: line.location + spaces) == space {
        spaces += 1
      }
      let back = spaces == 0 ? 0 : (spaces % tabWidth == 0 ? tabWidth : spaces % tabWidth)
      return (line.location, -back)
    }
    return shifted(text, selection, lines: lines, changes: changes) { line, change in
      String(line.dropFirst(-change.delta))
    }
  }

  /// The lines rewritten as one replacement, the selection kept on the same text: a start
  /// at a line's beginning stays there (so whole lines stay whole), anything else moves
  /// with its text, and a place in removed indentation goes to the line's start.
  private static func shifted(
    _ text: NSString, _ selection: NSRange, lines: [NSRange],
    changes: [(start: Int, delta: Int)], rewrite: (String, (start: Int, delta: Int)) -> String
  ) -> Edit {
    let block = NSRange(
      location: lines[0].location, length: NSMaxRange(lines[lines.count - 1]) - lines[0].location)
    let rewritten = zip(lines, changes).map { rewrite(text.substring(with: $0), $1) }.joined()
    func map(_ offset: Int, keepsLineStart: Bool) -> Int {
      var shift = 0
      for change in changes where change.start <= offset {
        if change.delta > 0 {
          if offset > change.start || !keepsLineStart { shift += change.delta }
        } else if offset >= change.start - change.delta {
          shift += change.delta
        } else {
          shift -= offset - change.start
        }
      }
      return offset + shift
    }
    let isRange = selection.length > 0
    let start = map(selection.location, keepsLineStart: isRange)
    let end = isRange ? map(NSMaxRange(selection), keepsLineStart: false) : start
    return Edit(
      range: block, text: rewritten, selection: NSRange(location: start, length: end - start))
  }

  /// Tab with nothing selected: spaces to the next 4-column stop.
  public static func tab(_ text: NSString, at caret: Int) -> Edit {
    let spaces = tabWidth - column(text, at: caret) % tabWidth
    return Edit(
      range: NSRange(location: caret, length: 0),
      text: String(repeating: " ", count: spaces),
      selection: NSRange(location: caret + spaces, length: 0))
  }

  // MARK: - Return

  /// Return keeps the line's indent; a line left holding only its indent is trimmed.
  public static func newline(_ text: NSString, _ selection: NSRange) -> Edit {
    let start = line(text, at: selection.location).location
    let before = text.substring(with: NSRange(location: start, length: selection.location - start))
    let indent = String(before.prefix { $0 == " " || $0 == "\t" })
    let insert = "\n" + indent
    // Only indent before the caret: the line it leaves would hold nothing but that.
    let range =
      !before.isEmpty && indent.count == before.count
      ? NSRange(location: start, length: NSMaxRange(selection) - start) : selection
    return Edit(
      range: range, text: insert,
      selection: NSRange(location: range.location + (insert as NSString).length, length: 0))
  }

  // MARK: - ⌘←

  /// Smart ⌘←: to the line's first non-blank character, or from there to column 0.
  public static func lineStart(_ text: NSString, from caret: Int) -> Int {
    let start = line(text, at: caret).location
    let firstText = start + indentLength(text, lineStart: start)
    let lineEnd = lineContentEnd(text, line: line(text, at: caret))
    // A line of only blanks has no first character: column 0.
    if firstText >= lineEnd { return start }
    return caret == firstText ? start : firstText
  }

  /// Where a line's text ends, before its line break.
  public static func lineContentEnd(_ text: NSString, line: NSRange) -> Int {
    var end = NSMaxRange(line)
    while end > line.location, isBreak(text.character(at: end - 1)) { end -= 1 }
    return end
  }

  // MARK: - The whole line

  /// ⌘C and ⌘X with nothing selected take the caret's whole line, its line break
  /// included (added if it's the last line and has none, so it pastes as a line).
  public static func wholeLine(_ text: NSString, at caret: Int) -> (range: NSRange, text: String) {
    let range = line(text, at: caret)
    var copied = text.substring(with: range)
    if !copied.hasSuffix("\n") && !copied.hasSuffix("\r") { copied += "\n" }
    return (range, copied)
  }

  /// Pasting a whole line with nothing selected: above the caret's line, the caret staying
  /// on its own text.
  public static func pasteLineAbove(_ text: NSString, line pasted: String, at caret: Int) -> Edit {
    let start = line(text, at: caret).location
    let length = (pasted as NSString).length
    return Edit(
      range: NSRange(location: start, length: 0), text: pasted,
      selection: NSRange(location: caret + length, length: 0))
  }

  // MARK: - Characters

  private static let tab = unichar(9)
  private static let space = unichar(32)
  private static func isBlank(_ c: unichar) -> Bool { c == space || c == tab }
  private static func isBreak(_ c: unichar) -> Bool { c == 10 || c == 13 }
}
