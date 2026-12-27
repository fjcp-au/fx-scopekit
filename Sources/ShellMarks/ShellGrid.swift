/// One line of a terminal's buffer, as the row tagger needs it.
public struct ShellGridLine: Equatable, Sendable {
  /// The line continues the one above it (its row is a wrapped continuation).
  public var isWrapped: Bool
  /// The line's length without its trailing blanks; 0 for a blank row.
  public var trimmedLength: Int

  public init(isWrapped: Bool, trimmedLength: Int) {
    self.isWrapped = isWrapped
    self.trimmedLength = trimmedLength
  }
}

/// The part of a terminal emulator `ShellRowKinds` reads: the cursor, the screen's size and
/// the scrollback's lines, by scroll-invariant row number. It keeps the tagger free of any
/// emulator: `ShellMarksSwiftTerm` adapts SwiftTerm's `Terminal`, and a test can fake one.
///
/// Rows are scroll-invariant: row 0 is the first line ever written, and
/// `totalLinesTrimmed` is how many have gone off the top of the scrollback.
public protocol ShellGrid: AnyObject {
  /// Whether a full-screen program has the screen (its alternate buffer is showing).
  var isAlternate: Bool { get }
  var rows: Int { get }
  var cols: Int { get }
  /// Lines trimmed off the top of the scrollback so far.
  var totalLinesTrimmed: Int { get }
  /// The first visible row, counted from the top of the buffer's lines (scrolled position).
  var yDisp: Int { get }
  /// The cursor's column.
  var cursorX: Int { get }
  /// The cursor's row within the screen.
  var cursorY: Int { get }
  /// The line at scroll-invariant `row`; nil when there is none (past the end, or trimmed).
  func line(at row: Int) -> ShellGridLine?
}
