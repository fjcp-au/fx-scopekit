import ShellMarks
import SwiftTerm

/// SwiftTerm's `Terminal` as a `ShellGrid`: what `ShellRowKinds` reads of it. Holds the
/// terminal weakly.
public final class SwiftTermGrid: ShellGrid {
  private weak var terminal: Terminal?

  public init(terminal: Terminal) {
    self.terminal = terminal
  }

  public var isAlternate: Bool { terminal?.isCurrentBufferAlternate ?? false }
  public var rows: Int { terminal?.rows ?? 0 }
  public var cols: Int { terminal?.cols ?? 0 }
  public var totalLinesTrimmed: Int { terminal?.buffer.totalLinesTrimmed ?? 0 }
  public var yDisp: Int { terminal?.buffer.yDisp ?? 0 }
  public var cursorX: Int { terminal?.buffer.x ?? 0 }
  public var cursorY: Int { terminal?.buffer.y ?? 0 }

  public func line(at row: Int) -> ShellGridLine? {
    terminal?.getScrollInvariantLine(row: row).map {
      ShellGridLine(isWrapped: $0.isWrapped, trimmedLength: $0.getTrimmedLength())
    }
  }
}

extension ShellRowKinds {
  /// A tagger for `terminal`, registered to receive its OSC 7717 marks. It holds the
  /// adapter; call `sync()` after each chunk of bytes fed to the terminal.
  public static func attach(to terminal: Terminal) -> ShellRowKinds {
    let grid = SwiftTermGrid(terminal: terminal)
    let kinds = ShellRowKinds(grid: grid)
    terminal.registerOscHandler(code: 7717) { [weak kinds] payload in
      kinds?.receive(payload: payload)
    }
    return kinds
  }
}
