import Foundation

import MacsSharedCore

/// A tool call's full arguments, for its row's expander, on the Mac and the phone alike
/// (shared since 11 Nov; the Mac's own since 4 Nov): every argument as YAML (keys
/// sorted; the one already on the headline left out), and for `edit-file` (and its
/// `-unsandboxed` twin) its edits as an old/new diff — `- ` the old lines, `+ ` the new.
/// Pure formatting: each screen draws the lines, colouring them by `Line.Kind`.
public enum ToolArgumentLines {
  /// The most lines one value shows before `… N more lines`: a `write-file` of a whole
  /// file shouldn't bury the transcript.
  public static let maxValueLines = 40

  /// One line of the expander, and what it is, for its colour.
  public struct Line: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
      /// An argument as YAML.
      case plain
      /// `edit 2 of 3:`, over each of several edits.
      case heading
      /// An edit's old line (`- `).
      case removed
      /// An edit's new line (`+ `).
      case added
      /// `… N more lines`, where a value was capped.
      case more
    }

    public var text: String
    public var kind: Kind

    public init(_ text: String, _ kind: Kind = .plain) {
      self.text = text
      self.kind = kind
    }
  }

  /// The expander's lines for `arguments`, or nil to leave the row as it was: the
  /// runners (`run-shell` and the script runners) keep their tuned expand, and
  /// arguments with nothing beyond the headline add nothing.
  public static func lines(tool: String, headline: String, arguments: [String: ToolArgumentValue]?)
    -> [String]?
  {
    styledLines(tool: tool, headline: headline, arguments: arguments)?.map(\.text)
  }

  /// `lines`, each with its kind.
  public static func styledLines(
    tool: String, headline: String, arguments: [String: ToolArgumentValue]?
  ) -> [Line]? {
    guard let arguments else { return nil }
    let tool = baseName(tool)
    if tool.hasPrefix("run-") { return nil }
    let edits = tool == "edit-file" ? Self.edits(in: arguments) : []
    let diffKeys: Set<String> = edits.isEmpty ? [] : ["old_string", "new_string", "edits"]
    let rest = arguments.keys.sorted().filter { key in
      !diffKeys.contains(key) && !(arguments[key]?.string == headline && !headline.isEmpty)
    }
    let lines = rest.flatMap { styledYAML(key: $0, value: arguments[$0]!) } + styledDiff(edits)
    return lines.isEmpty ? nil : lines
  }

  /// A tool's name as matched here: `ToolFormat.normalized`, less any `-unsandboxed`
  /// (a twin's arguments read as its sandboxed self's).
  public static func baseName(_ tool: String) -> String {
    let name = ToolFormat.normalized(tool)
    return name.hasSuffix(unsandboxed) ? String(name.dropLast(unsandboxed.count)) : name
  }

  private static let unsandboxed = "-unsandboxed"

  // MARK: edit-file

  public struct Edit: Equatable, Sendable {
    public var old: String
    public var new: String

    public init(old: String, new: String) {
      self.old = old
      self.new = new
    }
  }

  /// The single form's `old_string`/`new_string`, or the batch form's `edits` list.
  public static func edits(in arguments: [String: ToolArgumentValue]) -> [Edit] {
    if let old = arguments["old_string"]?.string, let new = arguments["new_string"]?.string {
      return [Edit(old: old, new: new)]
    }
    guard case .array(let items)? = arguments["edits"] else { return [] }
    let edits = items.compactMap { item -> Edit? in
      guard case .object(let edit) = item, let old = edit["old_string"]?.string,
        let new = edit["new_string"]?.string
      else { return nil }
      return Edit(old: old, new: new)
    }
    // A list that isn't all edits shows as plain YAML instead.
    return edits.count == items.count ? edits : []
  }

  /// The edits as a diff: each one's old lines `- `, then its new lines `+ `, headed
  /// `edit 2 of 3:` when there are several.
  public static func diff(_ edits: [Edit]) -> [String] { styledDiff(edits).map(\.text) }

  /// `diff`, each line with its kind.
  public static func styledDiff(_ edits: [Edit]) -> [Line] {
    edits.enumerated().flatMap { index, edit -> [Line] in
      let heading = edits.count > 1 ? [Line("edit \(index + 1) of \(edits.count):", .heading)] : []
      return heading + capped(lines(of: edit.old), prefix: "- ", kind: .removed)
        + capped(lines(of: edit.new), prefix: "+ ", kind: .added)
    }
  }

  // MARK: YAML

  /// One argument as YAML: `key: value` on one line, a multi-line string as a block
  /// (`key: |` and its lines indented), a structure through `ToolFormat.render`.
  public static func yaml(key: String, value: ToolArgumentValue) -> [String] {
    styledYAML(key: key, value: value).map(\.text)
  }

  private static func styledYAML(key: String, value: ToolArgumentValue) -> [Line] {
    switch value {
    case .string(let text) where text.contains("\n"):
      return [Line("\(key): |")] + capped(lines(of: text), prefix: "  ", kind: .plain)
    case .array, .object:
      let rendered = ToolFormat.render(.object([(key, structured(value))]), indent: "")
      return capped(rendered, prefix: "", kind: .plain)
    default:
      return [Line("\(key): \(scalar(value))")]
    }
  }

  private static func structured(_ value: ToolArgumentValue) -> ToolFormat.Value {
    switch value {
    case .array(let items): .array(items.map(structured))
    case .object(let object): .object(object.keys.sorted().map { ($0, structured(object[$0]!)) })
    default: .scalar(scalar(value))
    }
  }

  /// A scalar as the replay words it: integers without `.0`, `null`, `true`/`false`.
  public static func scalar(_ value: ToolArgumentValue) -> String {
    switch value {
    case .string(let text): text
    case .null: "null"
    case .bool(let bool): bool ? "true" : "false"
    case .number(let number):
      number.rounded() == number && abs(number) < 1e15 ? String(Int(number)) : String(number)
    case .array, .object: ""
    }
  }

  private static func lines(of text: String) -> [String] {
    let trimmed = text.hasSuffix("\n") ? String(text.dropLast()) : text
    return trimmed.components(separatedBy: "\n")
  }

  /// `lines` prefixed, at most `maxValueLines` of them, then `… N more lines`.
  private static func capped(_ lines: [String], prefix: String, kind: Line.Kind) -> [Line] {
    guard lines.count > maxValueLines else { return lines.map { Line(prefix + $0, kind) } }
    let hidden = lines.count - maxValueLines
    return lines.prefix(maxValueLines).map { Line(prefix + $0, kind) }
      + [Line(prefix + "… \(hidden) more line\(hidden == 1 ? "" : "s")", .more)]
  }
}
