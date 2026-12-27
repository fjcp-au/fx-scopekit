import Foundation
import Markdown

// A Markdown file read as a document (fx-agents-arch's viewer sessions design): the
// transcript's parser, plus what a file has and an answer doesn't. The views that draw it
// live in each app.

extension MarkdownBlocks {
  /// A Markdown file's blocks: as `parse`, and
  /// - front matter (a leading `---` block) as a small table;
  /// - a picture on a line of its own as an `image` block;
  /// - a rule as a `rule` block;
  /// - a `[[target]]` or `[[target|label]]` link as a link to `target.md`.
  public static func parseDocument(_ markdown: String) -> [MarkdownBlock] {
    let (fields, body) = frontMatter(of: markdown)
    var blocks: [MarkdownBlock] = fields.map { [$0] } ?? []
    for child in Document(parsing: body).children {
      if let images = (child as? Paragraph).flatMap(pictures(of:)) {
        blocks.append(contentsOf: images)
      } else if child is ThematicBreak {
        blocks.append(.init(kind: .rule))
      } else {
        blocks.append(contentsOf: block(child))
      }
    }
    return blocks.map(wikilinked)
  }

  /// A heading's anchor, as GitHub makes it: lower case, letters, digits, `-` and `_`
  /// kept, spaces to `-`, everything else dropped. What `#anchor` links are matched to.
  public static func slug(_ heading: String) -> String {
    var slug = ""
    for character in heading.lowercased() {
      if character.isLetter || character.isNumber || character == "-" || character == "_" {
        slug.append(character)
      } else if character == " " {
        slug.append("-")
      }
    }
    return slug
  }

  // MARK: Front matter

  /// Splits a leading `---` … `---` block off: its fields as a table (or, when they
  /// don't read as `key: value` lines, as code), and the rest of the file.
  static func frontMatter(of markdown: String) -> (block: MarkdownBlock?, body: String) {
    let lines = markdown.split(separator: "\n", omittingEmptySubsequences: false)
    func trimmed(_ line: Substring) -> String { line.trimmingCharacters(in: .whitespaces) }
    guard let first = lines.first, trimmed(first) == "---",
      let end = lines.dropFirst().firstIndex(where: { ["---", "..."].contains(trimmed($0)) })
    else { return (nil, markdown) }
    let inner = lines[1..<end]
    let body = lines[(end + 1)...].joined(separator: "\n")
    guard inner.contains(where: { !trimmed($0).isEmpty }) else { return (nil, body) }

    var rows: [(key: String, value: String)] = []
    var readable = true
    for line in inner {
      let text = trimmed(line)
      if text.isEmpty || text.hasPrefix("#") { continue }
      let indented = line.first == " " || line.first == "\t" || text.hasPrefix("- ")
      if indented, !rows.isEmpty {
        // A value that runs on (a list, a folded string): joined onto its key's.
        let more = text.hasPrefix("- ") ? String(text.dropFirst(2)) : text
        let last = rows.count - 1
        rows[last].value += rows[last].value.isEmpty ? more : ", " + more
      } else if let colon = text.firstIndex(of: ":"), colon != text.startIndex {
        let value = text[text.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        rows.append((String(text[..<colon]), unquoted(value)))
      } else {
        readable = false
        break
      }
    }
    guard readable, !rows.isEmpty else {
      return (.init(kind: .code(language: "yaml", code: inner.joined(separator: "\n"))), body)
    }
    let table = MarkdownBlock.Kind.table(
      header: [[Run(text: "Front matter")], [Run(text: "")]],
      alignments: [.leading, .leading],
      rows: rows.map { [[Run(text: $0.key, bold: true)], [Run(text: $0.value)]] })
    return (.init(kind: table), body)
  }

  private static func unquoted(_ value: String) -> String {
    guard value.count >= 2, let first = value.first, first == value.last,
      first == "\"" || first == "'"
    else { return value }
    return String(value.dropFirst().dropLast())
  }

  // MARK: Pictures

  /// The pictures of a paragraph that holds nothing else; nil when it has any text.
  private static func pictures(of paragraph: Paragraph) -> [MarkdownBlock]? {
    var images: [MarkdownBlock] = []
    for child in paragraph.children {
      switch child {
      case let image as Markdown.Image:
        guard let source = image.source, !source.isEmpty else { return nil }
        images.append(.init(kind: .image(source: source, alt: plainText(image))))
      case is SoftBreak, is LineBreak:
        continue
      case let text as Markdown.Text
      where text.string.trimmingCharacters(in: .whitespaces).isEmpty:
        continue
      default:
        return nil
      }
    }
    return images.isEmpty ? nil : images
  }

  // MARK: Wikilinks

  private static func wikilinked(_ block: MarkdownBlock) -> MarkdownBlock {
    func item(_ item: MarkdownBlock.Kind.Item) -> MarkdownBlock.Kind.Item {
      .init(runs: wikilinked(item.runs), nested: item.nested.map(wikilinked), task: item.task)
    }
    switch block.kind {
    case .paragraph(let runs):
      return .init(kind: .paragraph(runs: wikilinked(runs)))
    case .quote(let runs):
      return .init(kind: .quote(runs: wikilinked(runs)))
    case .bulletList(let items):
      return .init(kind: .bulletList(items: items.map(item)))
    case .numberedList(let items):
      return .init(kind: .numberedList(items: items.map(item)))
    case .table(let header, let alignments, let rows):
      return .init(
        kind: .table(
          header: header.map(wikilinked), alignments: alignments,
          rows: rows.map { $0.map(wikilinked) }))
    case .heading(let level, let text, let runs):
      return .init(kind: .heading(level: level, text: text, runs: wikilinked(runs)))
    case .code, .image, .rule:
      return block
    }
  }

  /// `[[target]]` and `[[target|label]]` in plain text become links. The parser may
  /// hand the brackets over in pieces, so runs of one style are joined first.
  static func wikilinked(_ runs: [Run]) -> [Run] {
    guard runs.contains(where: { $0.text.contains("[") }) else { return runs }
    var joined: [Run] = []
    for run in runs {
      if var last = joined.last, sameStyle(last, run) {
        last.text += run.text
        joined[joined.count - 1] = last
      } else {
        joined.append(run)
      }
    }
    return joined.flatMap { run -> [Run] in
      guard !run.inlineCode, run.linkDestination == nil else { return [run] }
      var pieces: [Run] = []
      var rest = Substring(run.text)
      while let open = rest.range(of: "[["), let close = rest[open.upperBound...].range(of: "]]") {
        let inner = rest[open.upperBound..<close.lowerBound]
        guard let link = wikilink(String(inner)) else {
          // Not a link after all: the brackets stay text, and the search moves on.
          var plain = run
          plain.text = String(rest[..<open.upperBound])
          pieces.append(plain)
          rest = rest[open.upperBound...]
          continue
        }
        if open.lowerBound > rest.startIndex {
          var plain = run
          plain.text = String(rest[..<open.lowerBound])
          pieces.append(plain)
        }
        var linked = run
        linked.text = link.label
        linked.linkDestination = link.destination
        pieces.append(linked)
        rest = rest[close.upperBound...]
      }
      if !rest.isEmpty {
        var plain = run
        plain.text = String(rest)
        pieces.append(plain)
      }
      return pieces
    }
  }

  private static func sameStyle(_ a: Run, _ b: Run) -> Bool {
    var a = a
    a.text = b.text
    return a == b
  }

  /// What `[[inner]]` links to: a `wiki:` destination (see `WikiLink`) holding the file
  /// part as written and, with a `#heading`, its slug. Nil when it isn't one line of text
  /// with a target.
  static func wikilink(_ inner: String) -> (label: String, destination: String)? {
    guard !inner.contains("\n"), !inner.contains("["), !inner.contains("]") else { return nil }
    let parts = inner.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
    let target = parts[0].trimmingCharacters(in: .whitespaces)
    guard !target.isEmpty else { return nil }
    let label = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : target
    let pieces = target.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
    // The target is sent percent-decoded (the wire's rule) and `destination` encodes it once.
    let written = String(pieces[0])
    let file = written.removingPercentEncoding ?? written
    let heading = pieces.count > 1 ? slug(String(pieces[1])) : nil
    // `[[#heading]]` alone is a plain link to a heading of this document.
    let destination = file.isEmpty ? "#" + (heading ?? "") : WikiLink.destination(file: file, heading: heading)
    return (label.isEmpty ? target : label, destination)
  }
}

/// The destination a `[[wiki link]]` carries: `wiki:` and the percent-encoded file part as
/// written, then `#` and the heading's slug when there is one. The one home of the scheme;
/// the viewer process resolves the file part (`ViewerDocument.wikiLink`).
public enum WikiLink {
  public static let scheme = "wiki:"

  /// The destination for `file` (as written, never empty) and an optional heading slug.
  public static func destination(file: String, heading: String? = nil) -> String {
    var allowed = CharacterSet.urlPathAllowed
    allowed.remove(charactersIn: "#?")
    var text = scheme + (file.addingPercentEncoding(withAllowedCharacters: allowed) ?? file)
    if let heading { text += "#" + heading }
    return text
  }

  /// The file part (percent-decoded) and heading slug of a `wiki:` destination; nil for
  /// any other destination.
  public static func parse(_ destination: String) -> (file: String, heading: String?)? {
    guard destination.hasPrefix(scheme) else { return nil }
    let rest = destination.dropFirst(scheme.count)
    let pieces = rest.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
    let file = String(pieces[0])
    guard !file.isEmpty else { return nil }
    return (file.removingPercentEncoding ?? file, pieces.count > 1 ? String(pieces[1]) : nil)
  }

  /// Where the target was read before the viewer process resolved it, and still is when it
  /// doesn't answer: beside the document, with `.md` added when it has no extension.
  public static func fallbackPath(_ file: String) -> String {
    (file as NSString).pathExtension.isEmpty ? file + ".md" : file
  }
}
