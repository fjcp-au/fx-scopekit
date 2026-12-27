import Foundation

/// A running tool call's output as a front end shows it (fx-microprotocol 1.81.0's
/// `tool-output`, `docs/tool-output.md`): the newest lines only, a bounded live tail
/// that the call's result replaces. Display only: nothing here reaches the model or the
/// record.
///
/// - **Lines:** text is split at `\n`; a `\r` returns to the start of the line, and what
///   follows overwrites it as a terminal would (a progress bar redraws in place).
/// - **Streams:** each line keeps the stream that wrote it; text from the other stream
///   starts a line of its own unless the open one is empty.
/// - **Bounds:** at most `maxLines` lines (the oldest go, counted in `linesDropped`),
///   each at most `maxLineLength` characters.
/// - **Skipped output:** `dropped` adds up the bytes the harness's throttle skipped.
public struct ToolOutputTail: Equatable, Sendable {
  public struct Line: Equatable, Hashable, Sendable {
    public var text: String
    public var stream: MicaOutputStream

    public init(_ text: String, _ stream: MicaOutputStream = .stdout) {
      self.text = text
      self.stream = stream
    }
  }

  /// The lines shown, oldest first; the last is still open (it may be empty, after a
  /// `\n`). Read `shownLines` to draw.
  public private(set) var lines: [Line] = []
  /// Bytes the harness skipped (`dropped`), in all.
  public private(set) var dropped = 0
  /// Lines that went off the top.
  public private(set) var linesDropped = 0

  /// "A few dozen lines" (arch, 12 Nov).
  public static let maxLines = 40
  /// Longer lines are cut, so one huge line can't cost the drawing.
  public static let maxLineLength = 1000

  /// Where the next character goes in the open line, in characters; past the end
  /// appends.
  private var column = 0

  public init() {}

  /// The tail made of `text` from `stream`.
  public init(_ text: String, stream: MicaOutputStream = .stdout, dropped: Int = 0) {
    append(text, stream: stream, dropped: dropped)
  }

  /// Nothing to show yet.
  public var isEmpty: Bool { shownLines.isEmpty && dropped == 0 }

  /// The lines to draw: an empty open line at the end (after a final `\n`) is left off.
  public var shownLines: [Line] {
    if let last = lines.last, last.text.isEmpty { return Array(lines.dropLast()) }
    return lines
  }

  /// Adds one `tool-output`'s text.
  public mutating func append(_ text: String, stream: MicaOutputStream, dropped: Int = 0) {
    self.dropped += max(dropped, 0)
    if let last = lines.last, last.stream != stream, !last.text.isEmpty {
      newLine(stream)
    }
    if lines.isEmpty { newLine(stream) }
    lines[lines.count - 1].stream = stream
    var open = Array(lines[lines.count - 1].text)
    for character in text {
      switch character {
      case "\n", "\r\n":
        lines[lines.count - 1].text = String(open)
        newLine(stream)
        open = []
      case "\r":
        column = 0
      default:
        if column < open.count {
          open[column] = character
        } else if open.count < Self.maxLineLength {
          open.append(character)
        }
        column = min(column + 1, Self.maxLineLength)
      }
    }
    lines[lines.count - 1].text = String(open)
  }

  private mutating func newLine(_ stream: MicaOutputStream) {
    lines.append(Line("", stream))
    column = 0
    if lines.count > Self.maxLines {
      let excess = lines.count - Self.maxLines
      lines.removeFirst(excess)
      linesDropped += excess
    }
  }
}
