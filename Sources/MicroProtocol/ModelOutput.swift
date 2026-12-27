import Foundation

/// What the model has sent back this turn, in order: its thinking, its reply and a line
/// where each tool call came. The working indicator's click shows it, as a tool call's
/// click shows its output. Live only: never logged, never kept past the next turn.
public struct ModelOutput: Equatable, Sendable {
  public enum Kind: Equatable, Sendable {
    case thinking, reply
    /// A tool call; its text is the tool's name.
    case tool
  }

  /// Where the turn stands, as the heading line says it.
  public enum State: Equatable, Sendable {
    case thinking, answering, waitingOnTool, done, ended

    /// The heading's words: `Model — thinking`, and so on.
    public var heading: String {
      switch self {
      case .thinking: return "Model — thinking"
      case .answering: return "Model — answering"
      case .waitingOnTool: return "Model — waiting on a tool"
      case .done: return "Model — done"
      case .ended: return "Model — ended"
      }
    }

    /// The turn is over: the next model event starts a new one.
    public var isFinished: Bool { self == .done || self == .ended }
  }

  public struct Part: Equatable, Sendable {
    public var kind: Kind
    public var text: String

    public init(kind: Kind, text: String) {
      self.kind = kind
      self.text = text
    }
  }

  /// The most text kept (UTF-8 bytes); the earliest goes first.
  public static let capBytes = 200 * 1024
  /// The line at the top of a text that was cut.
  public static let cutNote = "[earlier output cut]"

  public internal(set) var parts: [Part] = []
  public internal(set) var state: State = .thinking
  /// The cap cut the start off.
  public internal(set) var cut = false

  public init() {}

  /// Nothing has arrived: the view says "No model output yet".
  public var isEmpty: Bool { parts.isEmpty }

  /// The text as one string: the cut note, then the parts in order, a tool as `→ name`.
  public var text: String {
    var out = cut ? Self.cutNote + "\n" : ""
    for part in parts {
      switch part.kind {
      case .thinking, .reply: out += part.text
      case .tool: out += (out.isEmpty || out.hasSuffix("\n") ? "" : "\n") + "→ " + part.text + "\n"
      }
    }
    return out
  }

  /// Adds text to the last part when it is of the same kind, else as a new part.
  mutating func add(_ kind: Kind, _ text: String) {
    if kind != .tool, let last = parts.last, last.kind == kind {
      parts[parts.count - 1].text += text
    } else {
      parts.append(Part(kind: kind, text: text))
    }
    trim()
  }

  private mutating func trim() {
    var total = parts.reduce(0) { $0 + $1.text.utf8.count }
    guard total > Self.capBytes else { return }
    cut = true
    while total > Self.capBytes, let first = parts.first {
      let size = first.text.utf8.count
      let excess = total - Self.capBytes
      if size <= excess {
        parts.removeFirst()
        total -= size
      } else {
        // Cut the front of the first part by at least `excess` bytes, on a character
        // boundary, so the last `capBytes` (or a few bytes under) stay.
        var dropped = 0
        var index = first.text.startIndex
        while dropped < excess, index < first.text.endIndex {
          dropped += first.text[index].utf8.count
          index = first.text.index(after: index)
        }
        parts[0].text = String(first.text[index...])
        total -= dropped
      }
    }
  }
}
