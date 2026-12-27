import Foundation

/// What the user's focused editor or viewer shows, sent with his message on the prompt
/// gate's `line` (`editor_context`, fx-microprotocol 1.93.0, `docs/editor-context.md`):
/// the harness writes it into the message as `[editor: …]` lines, so the agent knows
/// what "this" means. Send it only to a MICA whose `hello` names
/// `MicaFeature.editorContext`.
public struct EditorContext: Equatable, Hashable, Sendable {
  public enum Kind: String, Equatable, Hashable, Sendable {
    case editor
    case viewer
  }

  /// A 1-based line and column; the column counts Unicode scalars from the line's
  /// start, as the editor's header shows it (`editor::position_at`).
  public struct Position: Equatable, Hashable, Sendable {
    public var line: Int
    public var column: Int

    public init(line: Int, column: Int) {
      self.line = line
      self.column = column
    }

    var object: [String: Any] { ["line": line, "column": column] }

    init?(object: Any?) {
      guard let object = object as? [String: Any] else { return nil }
      let f = MicaMessage.Fields(object)
      guard let line = f.int("line"), let column = f.int("column") else { return nil }
      self.init(line: line, column: column)
    }

    /// The position of `offset` (UTF-16) in `text`; nil when it falls outside the
    /// text or inside a surrogate pair.
    public static func at(_ offset: Int, in text: String) -> Position? {
      at(offset, in: text as NSString)
    }

    /// The same, on the editor's own storage: the lines counted by searching for line
    /// feeds, the column by the scalars of the last line alone, so a long file costs
    /// little.
    public static func at(_ offset: Int, in text: NSString) -> Position? {
      guard offset >= 0, offset <= text.length, EditorChange.isBoundary(offset, in: text) else {
        return nil
      }
      var line = 1
      var lineStart = 0
      while lineStart < offset {
        let found = text.range(
          of: "\n", options: .literal,
          range: NSRange(location: lineStart, length: offset - lineStart))
        guard found.location != NSNotFound else { break }
        line += 1
        lineStart = found.location + 1
      }
      let within = text.substring(with: NSRange(location: lineStart, length: offset - lineStart))
      return Position(line: line, column: within.unicodeScalars.count + 1)
    }
  }

  public struct Selection: Equatable, Hashable, Sendable {
    public var from: Position
    public var to: Position

    public init(from: Position, to: Position) {
      self.from = from
      self.to = to
    }
  }

  /// `EDITOR_CONTEXT_TEXT_CAP`: the selected text's most bytes (UTF-8); past it the
  /// text is left out and `truncatedLines` counts the selection's lines.
  public static let textCap = 4096

  public var kind: Kind
  /// Relative to the microspace root, `/`-separated.
  public var path: String
  /// Nil with nothing selected, and always for a viewer.
  public var selection: Selection?
  /// Nil for a viewer.
  public var cursor: Position?
  /// The selected text; nil with no selection, or past the cap.
  public var text: String?
  /// Past the cap: the selection's line count.
  public var truncatedLines: Int?
  /// The microspace's other open editors, relative to its root.
  public var alsoOpen: [String]
  /// The file's revision as its editor session counts it; nil when not known.
  public var rev: Int?

  public init(
    kind: Kind = .editor, path: String, selection: Selection? = nil, cursor: Position? = nil,
    text: String? = nil, truncatedLines: Int? = nil, alsoOpen: [String] = [], rev: Int? = nil
  ) {
    self.kind = kind
    self.path = path
    self.selection = selection
    self.cursor = cursor
    self.text = text
    self.truncatedLines = truncatedLines
    self.alsoOpen = alsoOpen
    self.rev = rev
  }

  /// A viewer's: the file alone.
  public static func viewer(path: String, alsoOpen: [String] = []) -> EditorContext {
    EditorContext(kind: .viewer, path: path, alsoOpen: alsoOpen)
  }

  /// An editor's, from its whole `text` and its selected `range` (UTF-16, as
  /// NSTextView keeps it): an empty range is the cursor alone. The cursor goes at the
  /// range's end. Capped. Nil when the range doesn't fall inside the text.
  public static func editor(
    path: String, text: String, selected range: NSRange, alsoOpen: [String] = [], rev: Int? = nil
  ) -> EditorContext? {
    editor(path: path, text: text as NSString, selected: range, alsoOpen: alsoOpen, rev: rev)
  }

  /// The same, on the editor's own storage.
  public static func editor(
    path: String, text: NSString, selected range: NSRange, alsoOpen: [String] = [],
    rev: Int? = nil
  ) -> EditorContext? {
    guard range.location != NSNotFound, range.length >= 0,
      let from = Position.at(range.location, in: text),
      let to = Position.at(range.location + range.length, in: text)
    else { return nil }
    guard range.length > 0 else {
      return EditorContext(path: path, cursor: to, alsoOpen: alsoOpen, rev: rev)
    }
    let selected = text.substring(with: range)
    return EditorContext(
      path: path, selection: Selection(from: from, to: to), cursor: to, text: selected,
      alsoOpen: alsoOpen, rev: rev
    ).capped()
  }

  /// With the text left out, and its lines counted, when it is over `textCap` bytes
  /// (`EditorContext::capped`).
  public func capped() -> EditorContext {
    guard let text, text.utf8.count > Self.textCap else { return self }
    var capped = self
    capped.text = nil
    capped.truncatedLines = Self.lineCount(text)
    return capped
  }

  /// Rust's `str::lines().count()`: a final newline ends the last line rather than
  /// starting another.
  static func lineCount(_ text: String) -> Int {
    guard !text.isEmpty else { return 0 }
    let breaks = text.utf8.reduce(0) { $0 + ($1 == UInt8(ascii: "\n") ? 1 : 0) }
    return text.hasSuffix("\n") ? breaks : breaks + 1
  }

  /// The chip's words: the file's name, then its lines (`EditorViews.swift · lines
  /// 42–48`); a viewer's name alone.
  public var label: String {
    let name = (path as NSString).lastPathComponent
    guard kind == .editor, let lines = linesLabel else { return name }
    return "\(name) · \(lines)"
  }

  /// The selection's line span for the chip: "lines 42–48", or "line 42"; the cursor's
  /// "line 120" without one; nil for a viewer. The span is the harness's own words for
  /// it (`[editor: …, lines 42–48 (…)]`), so the chip and what the agent reads agree.
  public var linesLabel: String? {
    guard kind == .editor else { return nil }
    if let selection {
      return selection.to.line == selection.from.line
        ? "line \(selection.from.line)" : "lines \(selection.from.line)–\(selection.to.line)"
    }
    return cursor.map { "line \($0.line)" }
  }

  /// The wire's object: every field, null (or empty) where it has no value.
  public var object: [String: Any] {
    func orNull(_ value: Any?) -> Any { value ?? NSNull() }
    return [
      "kind": kind.rawValue, "path": path,
      "selection": orNull(selection.map { ["from": $0.from.object, "to": $0.to.object] }),
      "cursor": orNull(cursor?.object), "text": orNull(text),
      "truncated_lines": orNull(truncatedLines), "also_open": alsoOpen, "rev": orNull(rev),
    ]
  }

  /// The human's message as a transcript shows it, from the text MICA filed: without
  /// the harness's lines (`Workdir.withoutTurnLine`), and the chip's words for the
  /// editor context it carried, if any. MICA writes the context as `[editor: …]` (the
  /// selected text below it in «»), or `[viewer: …]`, then `[also open: …]`, between
  /// the session line (if any) and `[cwd: …]` (fx-microharness's `editor_context.rs`);
  /// a transcript shows them as a quiet chip under the message (v1.103.0). A file
  /// session's `[file: $/path]` line (fx-microharness 2.1.1) is hidden with no chip: in
  /// a file session the file is obvious. So is the time line, `[now: …]`, which sits
  /// directly above `[cwd: …]`, below the file line and any editor or viewer block.
  public static func shown(message text: String) -> (text: String, chip: String?) {
    // the time line (`[now: …]`, directly above the turn line) goes first, then the file line
    let base = Workdir.withoutNowLine(text) ?? text
    guard let stripped = Workdir.withoutFileLine(base) else {
      let shown = shownWithoutFileLine(base)
      return shown.text == base && shown.chip == nil ? (text, nil) : shown
    }
    let shown = shownWithoutFileLine(stripped)
    // not the harness's lines after all: the text as it came
    return shown.text == stripped && shown.chip == nil ? (text, nil) : shown
  }

  /// The same for a `user` entry, with its `context` (`MicaRecordEntry.context`): when the
  /// entry has one, `text` is the human's words alone and comes back as typed, whatever it
  /// ends with (even a line that looks like `[cwd: …]`), and the chip is read from the
  /// context's lines; with none, the lines are inside `text` and `shown(message:)` parses
  /// them off, as it does for an older record.
  public static func shown(message text: String, context: String?) -> (text: String, chip: String?) {
    guard let context, !context.isEmpty else { return shown(message: text) }
    return (text, chip(inContext: context))
  }

  /// The chip for the editor or viewer lines in a context's lines, nil when it has none.
  /// The lines are the ones the message used to end in, so the same reading serves.
  static func chip(inContext context: String) -> String? {
    // the message's reading wants some text, a blank line, then the lines ending in the cwd line
    let probe = "x\n\n" + context
    let hasCwd = probe.range(of: Workdir.turnLinePrefix, options: .backwards) != nil
    return shown(message: hasCwd ? probe : probe + "\n[cwd: $/]").chip
  }

  private static func shownWithoutFileLine(_ text: String) -> (text: String, chip: String?) {
    guard text.hasSuffix("]"),
      let cwd = text.range(of: Workdir.turnLinePrefix, options: .backwards),
      !text[cwd.upperBound...].contains("\n")
    else { return (text, nil) }
    let head = text[..<cwd.lowerBound]
    var searchEnd = head.endIndex
    // the block starts at the last line start that reads as one: selected text may hold
    // lines of its own that start with "["
    while let found = head.range(of: "\n[", options: .backwards, range: head.startIndex..<searchEnd) {
      searchEnd = found.lowerBound
      let blockStart = head.index(after: found.lowerBound)
      guard let chip = chip(ofBlock: head[blockStart...]) else { continue }
      let without = String(text[..<blockStart]) + String(text[text.index(after: cwd.lowerBound)...])
      let shown = Workdir.withoutTurnLine(without)
      // not the harness's lines after all: no turn line once they're gone
      guard shown != without else { break }
      return (shown, chip)
    }
    return (Workdir.withoutTurnLine(text), nil)
  }

  /// The chip's words for MICA's context lines (`block`, from `[editor: ` or `[viewer: `
  /// to the end of the last line); nil when it isn't them.
  static func chip(ofBlock block: Substring) -> String? {
    var main = block
    if let also = block.range(of: "\n[also open: ", options: .backwards),
      !block[also.upperBound...].contains("\n"), block.hasSuffix("]")
    {
      main = block[..<also.lowerBound]
    }
    guard main.hasSuffix("]") else { return nil }
    func name(_ path: Substring) -> String { (String(path) as NSString).lastPathComponent }
    if main.hasPrefix("[viewer: ") {
      guard !main.contains("\n") else { return nil }
      return name(main.dropFirst("[viewer: ".count).dropLast())
    }
    guard main.hasPrefix("[editor: ") else { return nil }
    let header = main.prefix { $0 != "\n" }
    var body = header.dropFirst("[editor: ".count)
    if header.count < main.count {
      // the selected text follows, in «»
      let rest = main.dropFirst(header.count + 1)
      guard body.hasSuffix(" selected:"), rest.hasPrefix("«"), main.hasSuffix("»]") else {
        return nil
      }
      body = body.dropLast(" selected:".count)
    } else {
      body = body.dropLast()
    }
    if let at = body.range(of: ", cursor at ", options: .backwards) {
      let line = body[at.upperBound...].prefix { $0 != ":" }
      return "\(name(body[..<at.lowerBound])) · line \(line)"
    }
    if let span = body.range(of: ", line", options: .backwards) {
      let lines = body[body.index(after: span.lowerBound)...].dropFirst().prefix { $0 != "(" }
      return "\(name(body[..<span.lowerBound])) · \(lines.trimmingCharacters(in: .whitespaces))"
    }
    return name(body)
  }

  /// From the wire: a missing field reads as null, empty, or `editor` for `kind`; nil
  /// without a path.
  public init?(object: [String: Any]?) {
    guard let object else { return nil }
    let f = MicaMessage.Fields(object)
    guard let path = f.string("path") else { return nil }
    let selection = f.object("selection").flatMap { s -> Selection? in
      guard let from = Position(object: s["from"]), let to = Position(object: s["to"]) else {
        return nil
      }
      return Selection(from: from, to: to)
    }
    self.init(
      kind: f.string("kind").flatMap(Kind.init(rawValue:)) ?? .editor, path: path,
      selection: selection, cursor: Position(object: object["cursor"]), text: f.string("text"),
      truncatedLines: f.int("truncated_lines"), alsoOpen: f.strings("also_open"), rev: f.int("rev"))
  }
}
