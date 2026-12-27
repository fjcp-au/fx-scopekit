import Foundation

/// GFM's extended autolinks, which swift-markdown 0.6.0 does not give: a bare `http://…`,
/// `https://…` or `www.…` in running text becomes a link ("markdown officially": a bare
/// `https://…` is a link). Applied to the runs of a paragraph, a list item, a quote or a
/// table cell, never to text that is already a link or inline code.
///
/// The rules are the GFM spec's, bar one:
/// - the URL starts at the beginning of the text, after whitespace, or after `*`, `_`, `~` or `(`
/// - it runs to the next whitespace or `<`
/// - trailing `? ! . , : * _ ~ ' "` are not part of it, nor is a trailing `)` that has no
///   `(` in the URL to close
/// - a trailing `;` is not part of it either: that one is ours (GFM strips it only as the end
///   of an entity), agreed with FXMacroscope's `StaticAutolinks` so the two agree, so don't
///   "fix" it back
/// - a `www.` URL links to `http://www.…`
///
/// Bare e-mail addresses stay text. Known limits against cmark-gfm's own autolinker: a URL
/// with emphasis inside it (`https://x.com/_a_ b`) ends where cmark splits the text.
enum MarkdownAutolink {
  typealias Run = MarkdownBlock.Run

  /// The runs with each bare URL in their plain text made a link run of its own.
  static func link(_ runs: [Run]) -> [Run] {
    // cmark leaves a stray `_` or `*` as a text node of its own, so a URL may span several
    // runs of one style: look at each such group as one text, and leave a group with no URL
    // as it was.
    var out: [Run] = []
    var group: [Run] = []
    func flush() {
      defer { group = [] }
      guard let first = group.first else { return }
      let pieces = split(group.map(\.text).joined(), after: out.last?.text.last)
      guard pieces.contains(where: { $0.destination != nil }) else {
        out.append(contentsOf: group)
        return
      }
      for piece in pieces {
        var run = first
        run.text = piece.text
        run.linkDestination = piece.destination
        out.append(run)
      }
    }
    for run in runs {
      if isPlain(run), let first = group.first, sameStyle(first, run) {
        group.append(run)
      } else {
        flush()
        if isPlain(run) { group = [run] } else { out.append(run) }
      }
    }
    flush()
    return out
  }

  /// Text that may hold a bare URL: not a link already, not code.
  private static func isPlain(_ run: Run) -> Bool {
    run.linkDestination == nil && !run.inlineCode
  }

  private static func sameStyle(_ a: Run, _ b: Run) -> Bool {
    a.bold == b.bold && a.italic == b.italic && a.strikethrough == b.strikethrough
  }

  private static let schemes = ["https://", "http://", "www."]
  private static let startMarks: Set<Character> = ["*", "_", "~", "("]
  private static let trailing: Set<Character> = ["?", "!", ".", ",", ":", ";", "*", "_", "~", "'", "\""]

  /// `text` cut into its plain pieces and its URLs (a URL piece carries its destination).
  static func split(
    _ text: String, after previous: Character? = nil
  ) -> [(text: String, destination: String?)] {
    let chars = Array(text)
    var pieces: [(text: String, destination: String?)] = []
    var plainStart = 0
    var i = 0
    while i < chars.count {
      if let end = urlEnd(in: chars, at: i, after: previous) {
        if plainStart < i { pieces.append((String(chars[plainStart..<i]), nil)) }
        let url = String(chars[i..<end])
        pieces.append((url, url.lowercased().hasPrefix("www.") ? "http://" + url : url))
        plainStart = end
        i = end
      } else {
        i += 1
      }
    }
    if plainStart < chars.count { pieces.append((String(chars[plainStart...]), nil)) }
    return pieces.isEmpty ? [("", nil)] : pieces
  }

  /// Where the URL starting at `start` ends, or nil when none starts there.
  private static func urlEnd(in chars: [Character], at start: Int, after previous: Character?)
    -> Int?
  {
    // What stands before the URL: the text's own character, or, at its start, the last
    // character of the run before it (a link or code run, say).
    if let before = start > 0 ? chars[start - 1] : previous {
      guard before.isWhitespace || startMarks.contains(before) else { return nil }
    }
    guard let scheme = schemes.first(where: { hasPrefix($0, in: chars, at: start) }) else {
      return nil
    }
    var end = start + scheme.count
    while end < chars.count, !chars[end].isWhitespace, chars[end] != "<" { end += 1 }
    while end > start + scheme.count {
      let last = chars[end - 1]
      if trailing.contains(last) {
        end -= 1
      } else if last == ")", chars[start..<end].filter({ $0 == ")" }).count
        > chars[start..<end].filter({ $0 == "(" }).count
      {
        end -= 1
      } else {
        break
      }
    }
    // Something must follow the scheme: a host's first letter or digit.
    guard chars[(start + scheme.count)..<end].contains(where: { $0.isLetter || $0.isNumber })
    else { return nil }
    return end
  }

  private static func hasPrefix(_ prefix: String, in chars: [Character], at start: Int) -> Bool {
    let wanted = Array(prefix)
    guard start + wanted.count <= chars.count else { return false }
    for (offset, character) in wanted.enumerated()
    where chars[start + offset].lowercased() != String(character) {
      return false
    }
    return true
  }
}
