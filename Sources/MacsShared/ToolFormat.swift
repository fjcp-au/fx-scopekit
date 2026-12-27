import Foundation
import MacsSharedCore

/// How a tool row presents itself, everywhere FXMacroscope draws a transcript: the
/// Mac's pane and the phone's TranscriptScreen share this one implementation, so the
/// two screens cannot drift. All pure, so it is unit-testable — the views stay
/// renderers. Built for what MICA sends today (one plain `args` string per call) and
/// ready for what it may send tomorrow (structured args carrying edits or a response):
/// anything that parses as JSON or a JSON-ish superset expands as YAML, the rest
/// displays as it arrived.
public enum ToolFormat {
  // MARK: Names

  /// The tool name as it is matched: lowercase, spaces folded to hyphens (the wire
  /// says "RUN SAFE SCRIPT"; the tool's own name is "run-safe-script").
  public static func normalized(_ tool: String) -> String {
    tool.lowercased().replacingOccurrences(of: " ", with: "-")
  }

  /// The tool name a row labels itself with: MICA banners both shells "RUN SHELL" —
  /// the `.stop` attention carries the difference — and the yellow row should say
  /// "RUN SHELL UNSANDBOXED", because that is the tool that ran (the user). The suffix
  /// appends to the name as MICA sent it, casing and spacing included — rows display
  /// wire names verbatim. Every other name passes through, so a banner that already
  /// says "-unsandboxed" is not doubled.
  ///
  /// The web tools are the exception: MICA's live banner says `FETCH` and `SEARCH`, its
  /// replay `FETCH URL` and `WEB SEARCH`, so both read as the tool that ran, `FETCH URL`
  /// and `WEB SEARCH`, with `UNSANDBOXED` for the twin (the item 7 restyle, 10 Nov).
  public static func displayName(tool: String, attention: ToolAttention) -> String {
    if let web = webTool(tool) {
      let twin = attention == .stop || normalized(tool).hasSuffix(unsandboxedName)
      return web.label + (twin ? " UNSANDBOXED" : "")
    }
    guard normalized(tool) == "run-shell", attention == .stop else { return tool }
    return tool + " UNSANDBOXED"
  }

  /// The web tools, whose rows read like the others' (backlog: show network access
  /// like a tool): a fetch headlines its URL's host and path, a search its query.
  public enum WebTool: Equatable, Sendable {
    case fetch, search

    /// The row's label: the tool's own name, as the other rows' banners word theirs.
    public var label: String {
      switch self {
      case .fetch: "FETCH URL"
      case .search: "WEB SEARCH"
      }
    }
  }

  /// Which web tool `tool` names, by live banner (`FETCH`, `SEARCH`) or tool name
  /// (`fetch-url`, `web-search`, a replay's `FETCH URL`), twins included; nil for any
  /// other tool.
  public static func webTool(_ tool: String) -> WebTool? {
    var name = normalized(tool)
    if name.hasSuffix(unsandboxedName) { name = String(name.dropLast(unsandboxedName.count)) }
    switch name {
    case "fetch", "fetch-url": return .fetch
    case "search", "web-search": return .search
    default: return nil
    }
  }

  private static let unsandboxedName = "-unsandboxed"

  // MARK: Headline

  /// The headline's argument words, per the tool's shape: `run-safe-script` shows only
  /// the script's name (the user: "omit the parameters from the first one, so it just says
  /// for example run safe script git commit"); everything else the args' first line.
  /// A fetch shows its URL's host and path (`fetchHeadline`), a search its query in
  /// quotes.
  public static func headline(tool: String, args: String) -> String {
    switch webTool(tool) {
    case .fetch: return fetchHeadline(url: firstLine(of: args))
    case .search:
      let query = firstLine(of: args)
      return query.isEmpty ? "" : "\"\(query)\""
    case nil: break
    }
    guard headlineOmitsArgs(tool: tool) else { return firstLine(of: args) }
    return args.split(separator: " ", maxSplits: 1).first.map(String.init) ?? ""
  }

  /// The longest fetch headline, in characters, before its path is cut: a first cut,
  /// for the user's check. The row cuts it again at its tail when the pane is narrower.
  public static let fetchHeadlineLimit = 60

  /// A fetch's headline: the URL without `https://` (any other scheme stays, so a
  /// plain `http://` fetch says so), the host always whole, the rest cut at its tail
  /// with `…` to fit `fetchHeadlineLimit` — the tail, as every long headline is cut,
  /// so the host leads. The expand shows the whole URL.
  public static func fetchHeadline(url: String) -> String {
    var text = url.trimmingCharacters(in: .whitespaces)
    if text.lowercased().hasPrefix("https://") { text = String(text.dropFirst("https://".count)) }
    guard text.count > fetchHeadlineLimit else { return text }
    let schemeEnd = text.range(of: "://")?.upperBound ?? text.startIndex
    let hostEnd = text[schemeEnd...].firstIndex { "/?#".contains($0) } ?? text.endIndex
    guard hostEnd < text.endIndex else { return text }  // all host: nothing to cut
    let host = text[..<hostEnd]
    let room = max(fetchHeadlineLimit - host.count - 1, 1)
    return String(host) + String(text[hostEnd...].prefix(room)) + "…"
  }

  /// The argument text the headline shows in full, which the Mac's expander then
  /// leaves out: a search's query; none for a fetch, whose headline may be cut, so
  /// the expand shows its whole URL; the headline itself for every other tool.
  public static func headlineArgument(tool: String, args: String) -> String {
    switch webTool(tool) {
    case .fetch: ""
    case .search: firstLine(of: args)
    case nil: headline(tool: tool, args: args)
    }
  }

  /// Whether the headline omits any arguments — the expand has parameters to show that
  /// the headline left out.
  public static func headlineOmitsArgs(tool: String) -> Bool {
    normalized(tool).hasPrefix("run-safe-script")
  }

  // MARK: Expanded body

  /// The expanded body below the headline: what the headline leaves out.
  ///
  /// - `run-safe-script`: nothing here — its parameters go through `scriptLines`.
  /// - `run-shell`: nothing here — the commands go through `shellLines`.
  /// - Anything else, multi-line args: the second and later lines, YAML when they parse
  ///   as structured data, verbatim when not (today's multi-line summaries).
  /// - Anything else, single-line args: nothing when they are plain text — a path or a
  ///   command is already on the headline, and echoing it back is the useless expand
  ///   the user called out — or the whole args as YAML when they parse (the richer
  ///   payloads MICA may send: an edit list, a response).
  public static func expandBody(tool: String, args: String) -> [String] {
    if headlineOmitsArgs(tool: tool) { return [] }
    if normalized(tool) == "run-shell" { return [] }
    let rest = restOfArgs(afterFirstLineOf: args)
    if !rest.isEmpty { return yamlLines(from: rest) }
    return parseStructured(args).map { render($0, indent: "") } ?? []
  }

  /// The expanded grey lines for the tools whose parameters the headline omits:
  /// run-safe-script's python-repr parameters as YAML (MICA sends
  /// `git-commit {'message': '…'}`), below the script's name.
  public static func scriptLines(tool: String, args: String) -> [String] {
    guard headlineOmitsArgs(tool: tool) else { return [] }
    let afterName = args.split(separator: " ", maxSplits: 1).dropFirst().joined(separator: " ")
    return yamlLines(from: afterName)
  }

  /// The expanded shell lines for a run-shell row: EVERY line of the command,
  /// `$ `-prefixed and grey — a multi-line command's headline shows only the first
  /// (white), so the expand shows all of them, the first duplicated on purpose
  /// (the user: "we should see all three commands… duplicating that command is okay").
  /// A single-line command gets none: the headline already says it.
  public static func shellLines(tool: String, args: String) -> [String] {
    guard normalized(tool) == "run-shell" else { return [] }
    let lines = args.components(separatedBy: "\n")
    guard lines.count > 1 else { return [] }
    return lines.map { "$ " + $0 }
  }

  /// The collapsed headline's `…` for a run-shell row — more commands hide behind
  /// the expand — nil for a single-line command (nothing hidden: no ellipsis, no
  /// count, the user) and when expanded. Was `+N`; the count read as random because it
  /// only ever fired on multi-line commands (the user, 21 Oct).
  public static func hiddenCount(tool: String, args: String, expanded: Bool) -> Int? {
    guard normalized(tool) == "run-shell", !expanded else { return nil }
    return args.components(separatedBy: "\n").count > 1 ? 0 : nil
  }

  /// How many commands a `run-shell` call held: its non-blank lines, at least one; nil
  /// for any other tool. A shell row says `+N` after the first command, N = commands − 1 (`moreCommandsText`).
  public static func commandCount(tool: String, args: String) -> Int? {
    guard normalized(tool) == "run-shell" else { return nil }
    let lines = args.components(separatedBy: "\n").filter {
      !$0.trimmingCharacters(in: .whitespaces).isEmpty
    }
    return max(1, lines.count)
  }

  /// The `+N` a shell row shows after its first command: the commands beyond it; nil for one command or another tool.
  public static func moreCommandsText(tool: String, args: String) -> String? {
    guard let count = commandCount(tool: tool, args: args), count > 1 else { return nil }
    return "+\(count - 1)"
  }

  /// The args' first line, and everything after it.
  public static func firstLine(of args: String) -> String {
    args.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(
      String.init)
      ?? ""
  }

  public static func restOfArgs(afterFirstLineOf args: String) -> String {
    guard let i = args.firstIndex(of: "\n") else { return "" }
    return String(args[args.index(after: i)...])
  }

  /// The log lines worth showing on expand: MICA's own narration of the call repeats
  /// the headline, so it is dropped — what remains is output or anything else MICA
  /// says about the call. run-shell narrates with "runs: "/"ran: " (and the
  /// unsandboxed call's "runs (unsandboxed) …", same narration, parenthesised) —
  /// those prefixes go whole, sandboxed and not (the user: the unsandboxed expand reads
  /// like the normal run shell's, dollar-prefixed lines only); the shell lines
  /// themselves are shown from the args (shellLines), not from the narration. Other
  /// tools' echoes are exact-match ("reads Support/Info.plist" against headline
  /// "Support/Info.plist"; an unsandboxed call's trailing " (UNSANDBOXED)" ignored).
  ///
  /// A current MICA (fx-microharness d64edb8) marks its narration on the wire and
  /// `MicaTranscript` drops it before it reaches a log; this list is the fallback for
  /// older MICAs, so it only has to match what they sent.
  public static func expandedLog(tool: String, args: String, log: [String]) -> [String] {
    // Narration the headline can never match (multi-line commands joined with
    // spaces) goes by prefix — MICA's "runs: date uptime", "runs (UNSANDBOXED): …".
    // run-safe-script's log is dropped whole below: it is all narration, and the
    // JSON payload in it duplicates the YAML the expand already shows grey (the user:
    // ditch the JSON).
    if normalized(tool) == "run-shell" {
      let prefixes = ["runs: ", "ran: ", "runs (unsandboxed)", "ran (unsandboxed)"]
      return log.filter { line in
        let lower = line.lowercased()
        return !prefixes.contains { lower.hasPrefix($0) }
      }
    }
    if headlineOmitsArgs(tool: tool) { return [] }
    // The web tools' narration names the argument, not the (cut, quoted) headline.
    let headline = webTool(tool) == nil ? headline(tool: tool, args: args) : firstLine(of: args)
    guard !headline.isEmpty else { return log }
    let echoes = [
      "runs: " + headline, "ran: " + headline,
      "reads " + headline, "read " + headline, "reads " + headline + " (binary)",
      "writes " + headline, "wrote " + headline,
      "edits " + headline, "edited " + headline,
      "fetches " + headline,
    ]
    let searches = webTool(tool) == .search  // banner or tool name, twin included
    return log.filter { line in
      let bare = line.hasSuffix(unsandboxedSuffix) ? String(line.dropLast(unsandboxedSuffix.count)) : line
      // The query arrives python-repr-quoted, so it goes by prefix.
      if searches && bare.hasPrefix("searches the web for ") { return false }
      return !echoes.contains(bare)
    }
  }

  private static let unsandboxedSuffix = " (UNSANDBOXED)"

  // MARK: Empty expansions

  /// The grey line under a row that expands to nothing real: content-bearing tools
  /// promise what the expansion would show — the readers their contents (a MICA-side
  /// richer-payload addition, backlog), edit-file its edits — while the rest admit
  /// nothing survived. An `-unsandboxed` twin reads as its sandboxed self.
  public static func emptyExpandLine(tool: String) -> String {
    switch ToolArgumentLines.baseName(tool) {
    case "edit-file":
      "to do: show edits"
    case "read-file", "write-file", "read-binary":
      "to do: show contents"
    default:
      "(no output)"
    }
  }

  // MARK: JSON-ish → YAML

  /// `text` as YAML lines when it parses as structured data (JSON, or the JSON-ish
  /// superset MICA's python-repr args use), else verbatim as one line.
  public static func yamlLines(from text: String) -> [String] {
    switch parseStructured(text) {
    case .some(let value): render(value, indent: "")
    case nil: text.isEmpty ? [] : [text]
    }
  }

  // MARK: Parsing

  /// What text parsed into: a scalar or a nested structure.
  public enum Value: Equatable {
    case scalar(String)
    case array([Value])
    case object([(key: String, value: Value)])

    public static func == (lhs: Value, rhs: Value) -> Bool {
      switch (lhs, rhs) {
      case (.scalar(let a), .scalar(let b)): a == b
      case (.array(let a), .array(let b)): a == b
      case (.object(let a), .object(let b)):
        a.count == b.count && zip(a, b).allSatisfy { $0.key == $1.key && $0.value == $1.value }
      default: false
      }
    }
  }

  /// Parses JSON, or a JSON-ish superset for MICA's python-repr `run-safe-script` args
  /// (single-quoted strings, bare keys, python `True`/`False`/`None`, trailing commas).
  /// Nil for anything else — a bare path, a shell command, prose. Scalars keep their
  /// source text, so `1.50` doesn't collapse to `1.5`.
  public static func parseStructured(_ text: String) -> Value? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.hasPrefix("{") || trimmed.hasPrefix("[") else { return nil }
    var parser = Parser(trimmed)
    guard let value = parser.parseValue(), parser.atEnd else { return nil }
    return value
  }

  /// One-pass recursive-descent parser for JSON and its superset.
  public struct Parser {
    private let characters: [Character]
    private var index = 0

    public init(_ text: String) { characters = Array(text) }

    public var atEnd: Bool { index >= characters.count }

    public mutating func parseValue() -> Value? {
      skipWhitespace()
      guard !atEnd else { return nil }
      switch characters[index] {
      case "{": return parseObject()
      case "[": return parseArray()
      case "\"", "'": return parseQuoted()
      default: return parseBare()
      }
    }

    private mutating func parseObject() -> Value? {
      index += 1  // {
      var pairs: [(String, Value)] = []
      skipWhitespace()
      if !atEnd, characters[index] == "}" {
        index += 1
        return .object([])
      }
      while !atEnd {
        skipWhitespace()
        guard let key = parseKey() else { return nil }
        skipWhitespace()
        guard !atEnd, characters[index] == ":" else { return nil }
        index += 1
        guard let value = parseValue() else { return nil }
        pairs.append((key, value))
        skipWhitespace()
        guard !atEnd else { return nil }
        if characters[index] == "," {
          index += 1
          skipWhitespace()
          // A trailing comma: `…, }` closes.
          if !atEnd, characters[index] == "}" {
            index += 1
            return .object(pairs)
          }
          continue
        }
        if characters[index] == "}" {
          index += 1
          return .object(pairs)
        }
        return nil
      }
      return nil
    }

    private mutating func parseKey() -> String? {
      skipWhitespace()
      guard !atEnd else { return nil }
      if characters[index] == "\"" || characters[index] == "'" { return parseString() }
      // A bare key: up to the colon (python repr, and lenient JSON-ish).
      let start = index
      while index < characters.count, !":}".contains(characters[index]) { index += 1 }
      let key = String(characters[start..<index]).trimmingCharacters(in: .whitespaces)
      return key.isEmpty ? nil : key
    }

    private mutating func parseArray() -> Value? {
      index += 1  // [
      var items: [Value] = []
      skipWhitespace()
      if !atEnd, characters[index] == "]" {
        index += 1
        return .array([])
      }
      while !atEnd {
        guard let value = parseValue() else { return nil }
        items.append(value)
        skipWhitespace()
        guard !atEnd else { return nil }
        if characters[index] == "," {
          index += 1
          skipWhitespace()
          // A trailing comma: `…, ]` closes.
          if !atEnd, characters[index] == "]" {
            index += 1
            return .array(items)
          }
          continue
        }
        if characters[index] == "]" {
          index += 1
          return .array(items)
        }
        return nil
      }
      return nil
    }

    private mutating func parseQuoted() -> Value? {
      guard let string = parseString() else { return nil }
      return .scalar(string)
    }

    private mutating func parseString() -> String? {
      guard !atEnd else { return nil }
      let quote = characters[index]
      index += 1
      var out = ""
      while index < characters.count {
        let c = characters[index]
        if c == quote {
          index += 1
          return out
        }
        // Escapes are read in the quoted flavour: JSON's set for `"` strings (python
        // repr of the same text is identical there), `\'` only for `'` strings, where
        // backslashes otherwise stay literal (a repr'd windows path stays `C:\x`).
        if c == "\\", index + 1 < characters.count {
          index += 1
          let e = characters[index]
          index += 1
          switch (quote, e) {
          case ("\"", "\""): out.append("\"")
          case ("\"", "\\"): out.append("\\")
          case ("\"", "/"): out.append("/")
          case ("\"", "b"): out.append("\u{8}")
          case ("\"", "f"): out.append("\u{C}")
          case ("\"", "n"): out.append("\n")
          case ("\"", "r"): out.append("\r")
          case ("\"", "t"): out.append("\t")
          case ("\"", "u"):
            guard index + 4 <= characters.count,
              let code = UInt32(String(characters[index..<index + 4]), radix: 16),
              let scalar = Unicode.Scalar(code)
            else { return nil }
            out.unicodeScalars.append(scalar)
            index += 4
          case ("'", "'"): out.append("'")
          default:
            if quote == "'" {
              out.append("\\")
              out.append(e)
            } else {
              return nil
            }
          }
          continue
        }
        out.append(c)
        index += 1
      }
      return nil  // unterminated
    }

    /// A bare scalar: `true`/`false`/`null`/`None` (either spelling), an integer or a
    /// float — verbatim.
    private mutating func parseBare() -> Value? {
      let start = index
      while index < characters.count, !"][},:\n".contains(characters[index]),
        characters[index] != " "
      {
        index += 1
      }
      let text = String(characters[start..<index])
      guard isBareScalar(text) else { return nil }
      return .scalar(text)
    }

    private mutating func skipWhitespace() {
      while index < characters.count, " \n\t\r".contains(characters[index]) { index += 1 }
    }
  }

  /// Whether a bare word is one of the scalars the parser accepts: the spellings of
  /// booleans and null, integers and floats (a leading sign, an exponent, `1.50`).
  public static func isBareScalar(_ text: String) -> Bool {
    if ["true", "false", "null", "None", "True", "False"].contains(text) { return true }
    return Double(text) != nil
  }

  // MARK: Rendering

  /// The YAML lines for `value` at `indent`. Insertion order, both for an object's keys
  /// and an array's items — a call's own order reads best. Top-level sequences render
  /// as `- ` items, the usual YAML.
  public static func render(_ value: Value, indent: String) -> [String] {
    switch value {
    case .scalar(let text): [indent + text]
    case .array(let items): renderArray(items, indent: indent)
    case .object(let pairs): renderObject(pairs, indent: indent)
    }
  }

  private static func renderArray(_ items: [Value], indent: String) -> [String] {
    if items.isEmpty { return [indent + "[]"] }
    return items.flatMap { renderArrayItem($0, indent: indent) }
  }

  private static func renderObject(_ pairs: [(key: String, value: Value)], indent: String)
    -> [String]
  {
    if pairs.isEmpty { return [indent + "{}"] }
    return pairs.flatMap { pair -> [String] in
      switch pair.value {
      case .scalar(let text): [indent + pair.key + ": " + text]
      case .array(let items):
        items.isEmpty
          ? [indent + pair.key + ": []"]
          : [indent + pair.key + ":"] + renderArray(items, indent: indent + "  ")
      case .object(let nested):
        nested.isEmpty
          ? [indent + pair.key + ": {}"]
          : [indent + pair.key + ":"] + renderObject(nested, indent: indent + "  ")
      }
    }
  }

  /// One sequence element at `indent`: `- ` rides the element's first line — a scalar
  /// or the first key of a nested container — with continuation lines aligned past it.
  private static func renderArrayItem(_ item: Value, indent: String) -> [String] {
    let inner = indent + "  "
    switch item {
    case .scalar(let text):
      return [indent + "- " + text]
    case .array(let items):
      if items.isEmpty { return [indent + "- []"] }
      let body = renderArray(items, indent: inner)
      return [indent + "- " + String(body[0].dropFirst(inner.count))] + body.dropFirst()
    case .object(let pairs):
      if pairs.isEmpty { return [indent + "- {}"] }
      let body = renderObject(pairs, indent: inner)
      return [indent + "- " + String(body[0].dropFirst(inner.count))] + body.dropFirst()
    }
  }
}
