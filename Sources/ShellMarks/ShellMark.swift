import Foundation

/// What a row of a folder session's shell output is (v1.108.0), from the kind mark the
/// shell process writes into the byte stream: `ESC ] 7717 ; kind=K [; origin=O] BEL`
/// (fx-microprotocol's `docs/shells.md`, "The kind mark"). Ordered by strength: the
/// strongest kind written to a row is the row's.
public enum RowKind: Int, Comparable, Sendable {
  case prompt = 0
  case stdout = 1
  case stderr = 2
  case command = 3

  public static func < (lhs: RowKind, rhs: RowKind) -> Bool { lhs.rawValue < rhs.rawValue }

  public init?(wire: String) {
    switch wire {
    case "prompt": self = .prompt
    case "command": self = .command
    case "stdout": self = .stdout
    case "stderr": self = .stderr
    default: return nil
    }
  }
}

/// Who ran a `command` row.
public enum MarkOrigin: String, Sendable {
  case agent
  case human
  case humanShared = "human-shared"
}

/// One kind mark: the kind that holds from the cursor on, until the next mark.
public struct ShellMark: Equatable, Sendable {
  public var kind: RowKind
  /// Only a `command` mark has one.
  public var origin: MarkOrigin?
  /// A row of a filtered command: the model got only the lines that matched,
  /// the ones marked `sent`. Set by the row tagger from the command's `filter=1`, not
  /// by the wire's kind marks of the output rows.
  public var filtered = false
  /// The model was sent this row (a `sent` mark was written on it).
  public var sent = false

  public init(
    kind: RowKind, origin: MarkOrigin? = nil, filtered: Bool = false, sent: Bool = false
  ) {
    self.kind = kind
    self.origin = origin
    self.filtered = filtered
    self.sent = sent
  }

  /// Whether a logical line (its wrapped rows' marks, in order) is dimmed: it
  /// is in a filtered command, and no row of it was sent. An unfiltered command, and
  /// rows with no marks (a shell that sends none), are never dimmed.
  public static func dims(_ rows: [ShellMark]) -> Bool {
    rows.contains { $0.filtered } && !rows.contains { $0.sent }
  }

  /// What an OSC 7717 payload is: a kind mark, or the `sent` mark of a filtered
  /// command's line (fx-microprotocol's `docs/shells.md`, "The filter").
  public enum Wire: Equatable, Sendable {
    case mark(ShellMark, filter: Bool)
    case sent
  }

  /// The wire's meaning of a payload (what follows the code's `;`): `sent`, or
  /// `kind=K[;origin=O][;filter=1]`. Unknown keys and unknown origins are ignored; an
  /// unknown or missing kind is nothing.
  public static func parseWire(_ payload: ArraySlice<UInt8>) -> Wire? {
    guard let text = String(bytes: payload, encoding: .utf8) else { return nil }
    if text == "sent" { return .sent }
    guard let mark = parse(payload) else { return nil }
    let filter = text.split(separator: ";").contains { $0 == "filter=1" }
    return .mark(mark, filter: filter && mark.kind == .command)
  }

  /// The mark in an OSC 7717 payload (`kind=K[;origin=O]`, what follows the code's
  /// `;`). Unknown keys and unknown origins are ignored; an unknown or missing kind
  /// is no mark.
  public static func parse(_ payload: ArraySlice<UInt8>) -> ShellMark? {
    guard let text = String(bytes: payload, encoding: .utf8) else { return nil }
    var kind: RowKind?
    var origin: MarkOrigin?
    for field in text.split(separator: ";", omittingEmptySubsequences: true) {
      let pair = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
      guard pair.count == 2 else { continue }
      switch pair[0] {
      case "kind": kind = RowKind(wire: String(pair[1]))
      case "origin": origin = MarkOrigin(rawValue: String(pair[1]))
      default: continue
      }
    }
    guard let kind else { return nil }
    return ShellMark(kind: kind, origin: kind == .command ? origin : nil)
  }

  /// The margin's text for a row of this mark.
  public var glyph: String {
    switch kind {
    case .command: origin == .agent ? "✨" : "$"
    case .prompt: "›"
    case .stdout: "1>"
    case .stderr: "2>"
    }
  }

  /// What the margin draws for the mark (v1.108.3): nothing for output, a warning
  /// triangle for error output, the `sparkles` symbol for an agent's command.
  public var marginItem: MarginItem? {
    switch (kind, origin) {
    case (.stdout, _): return nil
    case (.stderr, _): return .symbol("exclamationmark.triangle")
    case (.command, .agent): return .symbol("sparkles")
    default: return .glyph(glyph)
    }
  }

  /// The stronger of two marks on one row; the later wins a tie. The row is filtered, or
  /// sent, if either mark says so.
  public func strongest(with other: ShellMark) -> ShellMark {
    var winner = other.kind >= kind ? other : self
    winner.filtered = filtered || other.filtered
    winner.sent = sent || other.sent
    return winner
  }
}

/// One thing the shell margin draws beside a row (v1.108.3): text, or an SF Symbol drawn
/// as a template image. `wrap` marks a wrapped continuation row.
public enum MarginItem: Equatable, Sendable {
  case glyph(String)
  case symbol(String)

  public static let wrap = MarginItem.symbol("arrow.turn.down.right")
}
