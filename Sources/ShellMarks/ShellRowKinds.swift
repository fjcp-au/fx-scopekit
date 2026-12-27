import Foundation

/// Which kind each row of a shell's scrollback is (v1.108.0), for the margin: tagged
/// from the kind marks (`ShellMark`) the shell writes into its bytes.
///
/// A mark applies from the cursor on, until the next one: so the tagger tags the row the
/// mark arrives on, and `sync()` (after each chunk of bytes) tags every row the cursor
/// then moved onto. A row's kind is the strongest written to it (command, stderr,
/// stdout, prompt). Rows are keyed by their scroll-invariant number (rows trimmed off
/// the top before it included), so scrollback trimming costs nothing but pruning.
///
/// What it can't follow: a clear of the scrollback loses the tags it should, and a
/// resize that trims scrollback during its reflow shifts them by the trimmed lines.
public final class ShellRowKinds {
  private let strongGrid: any ShellGrid
  private var grid: (any ShellGrid)? { strongGrid }
  public private(set) var tags: [Int: ShellMark] = [:]
  /// The mark in force: what the rows the cursor reaches are.
  private var current: ShellMark?
  /// The last row `current` was applied to.
  private var lastRow = 0
  private var lastTop = 0
  private var wasAlternate = false

  /// Tags the rows of `grid`, which it holds (a grid must not hold the tagger back). Feed
  /// it each OSC 7717 payload with `receive(payload:)` and call `sync()` after each chunk of bytes.
  public init(grid: any ShellGrid) {
    strongGrid = grid
  }

  /// An OSC 7717 payload arrived (what follows the code's `;`): a kind mark or a `sent`
  /// mark, in the wire's form; anything else is nothing.
  public func receive(payload: ArraySlice<UInt8>) {
    switch ShellMark.parseWire(payload) {
    case .mark(let mark, let filter): receive(mark, filter: filter)
    case .sent: receiveSent()
    case nil: return
    }
  }

  // MARK: Tagging

  /// A mark arrived at the cursor. `filter` is a command mark's `filter=1`.
  public func receive(_ mark: ShellMark, filter: Bool = false) {
    guard let terminal = grid, !terminal.isAlternate else { return }
    didResize()
    resetIfCleared(terminal)
    let row = cursorRow(terminal)
    // What was written since the last tagging is the old mark's, up to this row (and on
    // it, if the cursor is past its start).
    cover(to: terminal.cursorX > 0 ? row : row - 1)
    // A filtered command's rows run from its command mark to the next prompt.
    switch mark.kind {
    case .command: filteredRun = filter
    case .prompt: filteredRun = false
    default: break
    }
    current = mark
    lastRow = row
    tag(row, mark)
  }

  /// A `sent` mark arrived: the model got the row the cursor is on (written just before
  /// its newline). With no kind marks before it (a shell that sends none) it's nothing.
  public func receiveSent() {
    guard let terminal = grid, !terminal.isAlternate else { return }
    didResize()
    resetIfCleared(terminal)
    guard current != nil else { return }
    let row = cursorRow(terminal)
    cover(to: row)
    tags[row]?.sent = true
  }

  /// Whether the rows the cursor reaches are those of a filtered command.
  private var filteredRun = false

  /// Bytes were fed: the rows the cursor moved onto are the current mark's.
  public func sync() {
    guard let terminal = grid else { return }
    didResize()
    beforeResize = nil  // a resize that left the columns alone has nothing to remap
    if terminal.isAlternate {
      wasAlternate = true
      return
    }
    resetIfCleared(terminal)
    let row = cursorRow(terminal)
    if wasAlternate {
      // The normal screen is back, with its cursor where it was: nothing was written.
      wasAlternate = false
      lastRow = row
    }
    // A cursor at the start of a row hasn't written to it yet: the row is the next
    // mark's (or the current one's, once something is written there).
    cover(to: terminal.cursorX > 0 ? row : row - 1)
    prune(below: terminal.totalLinesTrimmed)
  }

  private func cover(to row: Int) {
    guard let current else { return }
    let first = max(lastRow, grid?.totalLinesTrimmed ?? 0)
    if first <= row {
      for r in first...row { tag(r, current) }
    }
    lastRow = max(lastRow, row)
  }

  private func tag(_ row: Int, _ mark: ShellMark) {
    var mark = mark
    // The command typed is never dimmed, only the output after it.
    mark.filtered = filteredRun && mark.kind != .command
    mark.sent = false
    tags[row] = tags[row].map { $0.strongest(with: mark) } ?? mark
  }

  private func prune(below top: Int) {
    guard let lowest = tags.keys.min(), lowest < top else { return }
    tags = tags.filter { $0.key >= top }
  }

  /// A reset (`ESC c`) starts the numbering again.
  private func resetIfCleared(_ terminal: any ShellGrid) {
    let top = terminal.totalLinesTrimmed
    if top < lastTop {
      tags = [:]
      current = nil
      filteredRun = false
      lastRow = 0
    }
    lastTop = top
  }

  // MARK: Rows

  /// The scroll-invariant number of the row the cursor is on.
  public func cursorRow() -> Int {
    grid.map { cursorRow($0) } ?? 0
  }

  private func cursorRow(_ terminal: any ShellGrid) -> Int {
    let top = terminal.totalLinesTrimmed
    return top + max(0, lineCount(terminal) - terminal.rows) + terminal.cursorY
  }

  /// The lines the active buffer holds (scrollback and screen).
  private func lineCount(_ terminal: any ShellGrid) -> Int {
    let top = terminal.totalLinesTrimmed
    func has(_ n: Int) -> Bool { terminal.line(at: top + n) != nil }
    guard has(0) else { return 0 }
    var high = 1
    while has(high) { high *= 2 }
    var low = high / 2  // has(low), !has(high)
    while high - low > 1 {
      let mid = (low + high) / 2
      if has(mid) { low = mid } else { high = mid }
    }
    return high
  }

  /// Whether a full-screen program has the screen; the margin draws nothing then.
  public var onAlternateScreen: Bool { grid?.isAlternate ?? false }

  /// What the margin shows beside row `index` of the screen as scrolled (0 is the top
  /// of what's visible): the row's mark, unless the row is a wrapped continuation or
  /// blank.
  public func mark(visibleRow index: Int) -> ShellMark? {
    guard let terminal = grid, !terminal.isAlternate else { return nil }
    let row = terminal.totalLinesTrimmed + terminal.yDisp + index
    guard let mark = tags[row], let line = terminal.line(at: row),
      !line.isWrapped, line.trimmedLength > 0
    else { return nil }
    return mark
  }

  /// What the margin draws beside row `index` (v1.108.3): the wrap symbol on any wrapped
  /// continuation row, whatever its kind; otherwise the mark's item (none for output).
  public func item(visibleRow index: Int) -> MarginItem? {
    guard let terminal = grid, !terminal.isAlternate else { return nil }
    let row = terminal.totalLinesTrimmed + terminal.yDisp + index
    if let line = terminal.line(at: row), line.isWrapped {
      return line.trimmedLength > 0 ? .wrap : nil
    }
    return mark(visibleRow: index)?.marginItem
  }

  /// Whether the text of row `index` of the screen as scrolled is dimmed: the
  /// row's logical line (a wrapped line's rows go together, as the `sent` mark is on the
  /// last) is in a filtered command and wasn't sent to the model.
  public func isDimmed(visibleRow index: Int) -> Bool {
    guard let terminal = grid, !terminal.isAlternate else { return false }
    let row = terminal.totalLinesTrimmed + terminal.yDisp + index
    func wrapped(_ r: Int) -> Bool { terminal.line(at: r)?.isWrapped ?? false }
    var first = row
    while wrapped(first), first > terminal.totalLinesTrimmed { first -= 1 }
    var last = row
    while wrapped(last + 1) { last += 1 }
    return ShellMark.dims((first...last).compactMap { tags[$0] })
  }

  // MARK: Resizes

  /// The tags by logical line, as they were before a resize that may reflow the rows.
  private var beforeResize: (cols: Int, marks: [Int: ShellMark])?

  /// A resize is about to happen (it may come later, in a live resize): remember which
  /// logical line each tag is on, since a tag belongs to the line it was written on, not
  /// to a row number. Keeps the earliest while one is pending.
  public func willResize() {
    guard beforeResize == nil, let terminal = grid, !tags.isEmpty,
      !terminal.isAlternate
    else { return }
    beforeResize = (terminal.cols, logicalMarks(terminal))
  }

  /// The resize happened, if it did: moves the tags to where their logical lines went.
  public func didResize() {
    guard let pending = beforeResize, let terminal = grid, terminal.cols != pending.cols else {
      return
    }
    beforeResize = nil
    let top = terminal.totalLinesTrimmed
    var rebuilt: [Int: ShellMark] = [:]
    var ordinal = -1
    var row = top
    while let line = terminal.line(at: row) {
      if !line.isWrapped {
        ordinal += 1
        if let mark = pending.marks[ordinal] { rebuilt[row] = mark }
      }
      row += 1
    }
    tags = rebuilt
    lastTop = top
    lastRow = cursorRow(terminal)
  }

  /// The tags by the ordinal of the logical line (rows joined by wrapping) they are on,
  /// the strongest of the line's rows.
  private func logicalMarks(_ terminal: any ShellGrid) -> [Int: ShellMark] {
    var result: [Int: ShellMark] = [:]
    var ordinal = -1
    var row = terminal.totalLinesTrimmed
    while let line = terminal.line(at: row) {
      if !line.isWrapped { ordinal += 1 }
      if let mark = tags[row] {
        result[ordinal] = result[ordinal].map { $0.strongest(with: mark) } ?? mark
      }
      row += 1
    }
    return result
  }
}
