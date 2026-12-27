import Foundation

#if canImport(Observation)
  import Observation
#endif

/// Find and replace in an editor (v1.95.0, the user's hand checks of 13 Nov; fx-agents-arch's
/// `docs/editor-sessions-design.md`, "Scope: an editing environment"): a query, its
/// options and the replacement, searched off the main thread with a time limit; matches
/// highlighted live, the current one "3 of 17"; a bad pattern keeps the last good
/// highlights and says what's wrong. The engine here knows nothing of views: the pane
/// connects it to the text (`EditorFind.Text`). Moved from fx-macroscope's MacsEditor into
/// fx-scopekit's EditorCore so the phone's editor can use it; the system's find pasteboard
/// is the app's to connect (`EditorFind.sharedFind`), since it is AppKit's.

/// Match case, whole words, regular expression: each a key toggle (⌥⌘C, ⌥⌘W, ⌥⌘R).
public struct EditorFindOptions: Equatable, Sendable {
  public var matchCase = false
  public var wholeWord = false
  public var regex = false

  public init(matchCase: Bool = false, wholeWord: Bool = false, regex: Bool = false) {
    self.matchCase = matchCase
    self.wholeWord = wholeWord
    self.regex = regex
  }
}

/// What's wrong with a pattern or a replacement, in words.
public struct EditorFindError: Error, Equatable, Sendable {
  public let message: String

  public init(message: String) { self.message = message }
}

/// The engine: patterns, searches and replacements, on the text alone.
public enum EditorFindEngine {
  /// The most matches a search collects; the status says when there are more.
  static let matchCap = 100_000

  /// The expression a query compiles to: escaped unless it's a regular expression,
  /// bounded by word breaks for whole words, case-insensitive unless matching case.
  static func compile(_ query: String, _ options: EditorFindOptions) -> Swift.Result<
    NSRegularExpression, EditorFindError
  > {
    var pattern = options.regex ? query : NSRegularExpression.escapedPattern(for: query)
    if options.wholeWord { pattern = "\\b(?:\(pattern))\\b" }
    var flags: NSRegularExpression.Options = [.anchorsMatchLines]
    if !options.matchCase { flags.insert(.caseInsensitive) }
    do {
      return .success(try NSRegularExpression(pattern: pattern, options: flags))
    } catch {
      return .failure(EditorFindError(message: describe(error, pattern: query)))
    }
  }

  private static func describe(_ error: Error, pattern: String) -> String {
    let info = (error as NSError).userInfo
    if let reason = info["NSInvalidValue"] as? String, reason != pattern {
      return "Not a valid regular expression: \(reason)"
    }
    return "Not a valid regular expression"
  }

  /// One search's outcome: the matches (never empty ones), where each sits down the text
  /// (0 at the top, 1 at the foot, for the scroller's ticks), and whether it finished.
  struct Result: Equatable, Sendable {
    var ranges: [NSRange] = []
    var positions: [Double] = []
    /// False when the time limit or the cap stopped it: there may be more.
    var isComplete = true
  }

  /// Every non-empty match of `regex` in `text`, until `deadline` or `matchCap`.
  static func search(_ regex: NSRegularExpression, in text: String, deadline: Date) -> Result {
    let ns = text as NSString
    var result = Result()
    var checked = 0
    regex.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) {
      match, _, stop in
      checked += 1
      if checked % 256 == 0, Date() > deadline {
        result.isComplete = false
        stop.pointee = true
        return
      }
      guard let range = match?.range, range.length > 0 else { return }
      result.ranges.append(range)
      if result.ranges.count >= matchCap {
        result.isComplete = false
        stop.pointee = true
      }
    }
    result.positions = positions(of: result.ranges, in: ns)
    return result
  }

  /// Each range's line, as a share of the text's lines.
  static func positions(of ranges: [NSRange], in text: NSString) -> [Double] {
    guard !ranges.isEmpty else { return [] }
    var breaks: [Int] = []
    for at in 0..<text.length where text.character(at: at) == 10 { breaks.append(at) }
    let lines = Double(breaks.count + 1)
    var line = 0
    return ranges.map { range in
      while line < breaks.count, breaks[line] < range.location { line += 1 }
      return Double(line) / lines
    }
  }

  /// The names of a pattern's named groups, `(?<name>…)`.
  static func groupNames(in pattern: String) -> [String] {
    guard let finder = try? NSRegularExpression(pattern: #"\(\?<([A-Za-z][A-Za-z0-9]*)>"#)
    else { return [] }
    let ns = pattern as NSString
    return finder.matches(in: pattern, range: NSRange(location: 0, length: ns.length)).map {
      ns.substring(with: $0.range(at: 1))
    }
  }
}

/// A regular expression's replacement: `\1` and `$1` a group (`\0`, `$0` the whole
/// match), `${name}` a named group, `\n` a line break, `\t` a tab, `\$` a dollar, `\\` a
/// backslash; a group the pattern lacks is an error. Without a regular expression the
/// replacement is the text as typed.
public struct EditorReplacement: Equatable {
  public enum Piece: Equatable {
    case text(String)
    case group(Int)
    case named(String)
  }

  public let pieces: [Piece]

  /// The replacement as typed, nothing special in it.
  public static func literal(_ text: String) -> EditorReplacement { .init(pieces: [.text(text)]) }

  /// `template` against a pattern with `groups` numbered groups and `names` named ones.
  public static func parse(_ template: String, groups: Int, names: [String]) -> Swift.Result<
    EditorReplacement, EditorFindError
  > {
    var pieces: [Piece] = []
    var text = ""
    func flush() {
      if !text.isEmpty { pieces.append(.text(text)) }
      text = ""
    }
    var chars = Array(template)[...]
    func digits() -> Int? {
      let run = chars.prefix { $0.isASCII && $0.isNumber }
      guard !run.isEmpty else { return nil }
      chars = chars.dropFirst(run.count)
      return Int(String(run))
    }
    func group(_ number: Int) -> EditorFindError? {
      guard number <= groups else {
        return EditorFindError(
          message: "No group \(number): the pattern has \(groups == 1 ? "1 group" : "\(groups) groups")")
      }
      flush()
      pieces.append(.group(number))
      return nil
    }
    while let c = chars.popFirst() {
      switch c {
      case "\\":
        if let number = digits() {
          if let error = group(number) { return .failure(error) }
        } else if let next = chars.popFirst() {
          switch next {
          case "n": text.append("\n")
          case "t": text.append("\t")
          default: text.append(next)
          }
        } else {
          text.append("\\")
        }
      case "$":
        if let number = digits() {
          if let error = group(number) { return .failure(error) }
        } else if chars.first == "{", let close = chars.firstIndex(of: "}") {
          let name = String(chars[chars.index(after: chars.startIndex)..<close])
          chars = chars[chars.index(after: close)...]
          if let number = Int(name) {
            if let error = group(number) { return .failure(error) }
          } else if names.contains(name) {
            flush()
            pieces.append(.named(name))
          } else {
            return .failure(EditorFindError(message: "No group named \(name)"))
          }
        } else {
          text.append("$")
        }
      default:
        text.append(c)
      }
    }
    flush()
    return .success(EditorReplacement(pieces: pieces))
  }

  /// The replacement for one match of `text`.
  public func render(_ match: NSTextCheckingResult, in text: NSString) -> String {
    pieces.map { piece in
      switch piece {
      case .text(let string): return string
      case .group(let number):
        let range = match.range(at: number)
        return range.location == NSNotFound ? "" : text.substring(with: range)
      case .named(let name):
        let range = match.range(withName: name)
        return range.location == NSNotFound ? "" : text.substring(with: range)
      }
    }.joined()
  }
}

#if canImport(Observation)

/// One pane's find: the bar's state, the matches, and the moves between them.
@MainActor
@Observable
public final class EditorFind {
  /// What the find works on: the text and its selection, and changing them.
  public struct Text {
    public var string: () -> String
    public var selection: () -> NSRange
    public var select: (NSRange) -> Void
    public var highlight: (_ matches: [NSRange], _ positions: [Double], _ current: NSRange?) -> Void
    /// Replaces a range as one undoable edit, named for the undo menu; false if refused.
    public var replace: (_ range: NSRange, _ text: String, _ name: String) -> Bool
    public var canEdit: () -> Bool
    public var focusText: () -> Void

    public init(
      string: @escaping () -> String,
      selection: @escaping () -> NSRange,
      select: @escaping (NSRange) -> Void,
      highlight: @escaping (_ matches: [NSRange], _ positions: [Double], _ current: NSRange?) -> Void,
      replace: @escaping (_ range: NSRange, _ text: String, _ name: String) -> Bool,
      canEdit: @escaping () -> Bool,
      focusText: @escaping () -> Void
    ) {
      self.string = string
      self.selection = selection
      self.select = select
      self.highlight = highlight
      self.replace = replace
      self.canEdit = canEdit
      self.focusText = focusText
    }
  }

  /// The system's find string, shared with every app's ⌘E and ⌘G: the Mac's find
  /// pasteboard, read and written through these two closures. The phone has none.
  public struct SharedFind {
    public var read: () -> String?
    public var write: (String) -> Void

    public init(read: @escaping () -> String?, write: @escaping (String) -> Void) {
      self.read = read
      self.write = write
    }
  }

  public init() {}

  public var text: Text?
  /// Nil: nothing is shared (the phone's). macs sets it to its find pasteboard.
  public var sharedFind: SharedFind?
  /// How long a search may take before it stops with what it has.
  public var timeLimit: TimeInterval = 0.5

  public private(set) var isShown = false
  public private(set) var isReplacing = false
  /// Bumped to focus the find field (each ⌘F), so a second ⌘F refocuses it.
  public private(set) var focusRequest = 0
  public var query = "" {
    didSet { if query != oldValue { queryChanged() } }
  }
  public var replacement = ""
  public var options = EditorFindOptions() {
    didSet { if options != oldValue { search(moving: true) } }
  }

  public private(set) var matches: [NSRange] = []
  public private(set) var positions: [Double] = []
  public private(set) var current: Int?
  public private(set) var isComplete = true
  /// What's wrong with the query, while it's not a valid pattern.
  public private(set) var error: String?
  /// Bumped each time a move wraps past an end, for the brief sign.
  public private(set) var wraps = 0

  /// Where a query typed or changed looks from: the selection when typing began.
  private var anchor: Int?
  private var generation = 0
  private var task: Task<Void, Never>?
  private var regex: NSRegularExpression?

  // MARK: - Showing

  /// ⌘F, or ⌥⌘F (`replace`, where the text can be edited): shows the bar and focuses its
  /// field, taking the find pasteboard's string if the query is empty.
  public func show(replace: Bool = false) {
    isShown = true
    isReplacing = replace && (text?.canEdit() ?? false)
    if query.isEmpty, let shared = sharedFind?.read(), !shared.isEmpty {
      query = shared
    }
    focusRequest += 1
    search(moving: false)
  }

  /// Esc or Done: the bar goes, and its highlights; the cursor returns to the text.
  public func hide() {
    isShown = false
    isReplacing = false
    text?.highlight([], [], nil)
    text?.focusText()
  }

  // MARK: - The query and the options

  public func toggleMatchCase() { options.matchCase.toggle() }
  public func toggleWholeWord() { options.wholeWord.toggle() }
  public func toggleRegex() { options.regex.toggle() }

  private func queryChanged() {
    if anchor == nil { anchor = text?.selection().location }
    search(moving: true)
  }

  /// The text changed under the matches: search again, leaving the selection alone.
  public func textChanged() {
    guard isShown, !query.isEmpty else { return }
    search(moving: false)
  }

  /// Searches the text for the query. With `moving`, the first match from the anchor
  /// becomes the current one and is selected, as the search is typed.
  public func search(moving: Bool) {
    generation += 1
    task?.cancel()
    guard let text, !query.isEmpty else {
      regex = nil
      error = nil
      publish(.init(), moving: false)
      return
    }
    switch EditorFindEngine.compile(query, options) {
    case .failure(let failure):
      // The last good highlights stay; the field says what's wrong.
      error = failure.message
      return
    case .success(let compiled):
      error = nil
      regex = compiled
      let string = text.string()
      let deadline = Date().addingTimeInterval(timeLimit)
      let generation = generation
      let regex = UncheckedSendable(compiled)
      task = Task { [weak self] in
        let result = await Task.detached(priority: .userInitiated) {
          EditorFindEngine.search(regex.value, in: string, deadline: deadline)
        }.value
        guard let self, !Task.isCancelled, generation == self.generation else { return }
        self.publish(result, moving: moving)
      }
    }
  }

  /// Waits for the search under way, for the moves that need its matches (and for tests).
  public func settled() async { await task?.value }

  private func publish(_ result: EditorFindEngine.Result, moving: Bool) {
    matches = result.ranges
    positions = result.positions
    isComplete = result.isComplete
    let selection = text?.selection() ?? NSRange(location: 0, length: 0)
    if moving, let from = anchor ?? Optional(selection.location) {
      current = matches.firstIndex { $0.location >= from } ?? (matches.isEmpty ? nil : 0)
      if let current { text?.select(matches[current]) }
    } else {
      current = matches.firstIndex { $0 == selection }
    }
    highlight()
  }

  private func highlight() {
    guard isShown || current != nil else { return }
    text?.highlight(matches, positions, current.map { matches[$0] })
  }

  /// "3 of 17", "17 matches", "No matches", or nothing while there's no query; a "+" when
  /// the search stopped before the end.
  public var status: String {
    guard !query.isEmpty, error == nil || !matches.isEmpty else { return "" }
    let more = isComplete ? "" : "+"
    if matches.isEmpty { return isComplete ? "No matches" : "No matches yet" }
    if let current { return "\(current + 1) of \(matches.count)\(more)" }
    return "\(matches.count)\(more) \(matches.count == 1 && isComplete ? "match" : "matches")"
  }

  // MARK: - Moving

  /// ⌘G: the next match after the selection, wrapping to the first (with a brief sign).
  /// With the bar closed it searches first, taking the find pasteboard's string.
  public func next() async { await move(forward: true) }

  /// ⇧⌘G: the match before the selection, wrapping to the last.
  public func previous() async { await move(forward: false) }

  private func move(forward: Bool) async {
    if !isShown, let shared = sharedFind?.read(), !shared.isEmpty,
      shared != query
    {
      query = shared
    }
    guard !query.isEmpty, let text else { return }
    if matches.isEmpty || !isShown {
      anchor = nil
      search(moving: false)
      await settled()
    }
    guard !matches.isEmpty else { return }
    writeFindPasteboard()
    let selection = text.selection()
    let index: Int
    if forward {
      if let after = matches.firstIndex(where: { $0.location >= NSMaxRange(selection) }) {
        index = after
      } else {
        index = 0
        wraps += 1
      }
    } else {
      if let before = matches.lastIndex(where: { NSMaxRange($0) <= selection.location }) {
        index = before
      } else {
        index = matches.count - 1
        wraps += 1
      }
    }
    current = index
    anchor = nil
    text.select(matches[index])
    highlight()
  }

  // MARK: - The selection

  /// ⌘E: the selection becomes the query (escaped when it's a regular expression), and
  /// the system's find string.
  public func useSelectionForFind() {
    guard let text, let selected = selectedText(text) else { return }
    anchor = text.selection().location
    query = options.regex ? NSRegularExpression.escapedPattern(for: selected) : selected
    sharedFind?.write(selected)
  }

  /// ⇧⌘E: the selection becomes the replacement (its `\` and `$` escaped when it's a
  /// regular expression), and the bar shows it.
  public func useSelectionForReplace() {
    guard let text, text.canEdit(), let selected = selectedText(text) else { return }
    replacement =
      options.regex
      ? selected.replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "$", with: "\\$")
      : selected
    isShown = true
    isReplacing = true
    search(moving: false)
  }

  private func selectedText(_ text: Text) -> String? {
    let selection = text.selection()
    guard selection.length > 0 else { return nil }
    return (text.string() as NSString).substring(with: selection)
  }

  /// Return in the find field, ⌘G and ⌘E: the query becomes the system's find string.
  public func writeFindPasteboard() {
    guard !query.isEmpty, !options.regex else { return }
    sharedFind?.write(query)
  }

  // MARK: - Replacing

  /// The replacement for the current pattern, or what's wrong with it.
  public var replacementTemplate: Swift.Result<EditorReplacement, EditorFindError> {
    guard options.regex, let regex else { return .success(.literal(replacement)) }
    return EditorReplacement.parse(
      replacement, groups: regex.numberOfCaptureGroups,
      names: EditorFindEngine.groupNames(in: query))
  }

  /// What's wrong with the replacement, if anything.
  public var replacementError: String? {
    if case .failure(let error) = replacementTemplate { return error.message }
    return nil
  }

  /// Replace: the current match, then on to the next.
  public func replaceCurrent() async {
    guard let text, text.canEdit(), let regex, let current, current < matches.count,
      case .success(let template) = replacementTemplate
    else { return }
    let target = matches[current]
    let string = text.string() as NSString
    guard
      let match = regex.firstMatch(
        in: string as String, range: NSRange(location: target.location, length: string.length - target.location)),
      match.range == target
    else { return }
    let new = template.render(match, in: string)
    guard text.replace(target, new, "Replace") else { return }
    anchor = target.location + (new as NSString).length
    search(moving: true)
    await settled()
    anchor = nil
  }

  /// Replace All: every match, as one undoable edit spanning the first to the last.
  @discardableResult
  public func replaceAll() async -> Int {
    guard let text, text.canEdit(), let regex, case .success(let template) = replacementTemplate
    else { return 0 }
    let string = text.string() as NSString
    let found = regex.matches(in: string as String, range: NSRange(location: 0, length: string.length))
      .filter { $0.range.length > 0 }
    guard let first = found.first, let last = found.last else { return 0 }
    let span = NSRange(location: first.range.location, length: NSMaxRange(last.range) - first.range.location)
    var rebuilt = ""
    var at = span.location
    for match in found {
      rebuilt += string.substring(with: NSRange(location: at, length: match.range.location - at))
      rebuilt += template.render(match, in: string)
      at = NSMaxRange(match.range)
    }
    guard text.replace(span, rebuilt, "Replace All") else { return 0 }
    search(moving: false)
    await settled()
    return found.count
  }
}

/// Carries a value the compiler can't prove is safe across a task to one that only
/// reads it: an `NSRegularExpression`, immutable and documented as thread-safe.
struct UncheckedSendable<Value>: @unchecked Sendable {
  let value: Value
  init(_ value: Value) { self.value = value }
}

#endif
