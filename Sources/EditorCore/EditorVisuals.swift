import Foundation

// What the editor draws over the text so its bytes show (v1.97.0; fx-agents-arch's
// `editor-sessions-design.md`, "the visualisation"): tabs, line endings other than LF,
// and characters that draw nothing.
// Pure: the text view (`EditorTextView`) asks, and draws.

/// A line's ending.
public enum EditorLineEnding: String, Equatable, CaseIterable {
  case lf = "LF"
  case crlf = "CRLF"
  case cr = "CR"
}

/// How a text's lines end: a count of each kind.
public struct EditorEndings: Equatable {
  public var lf = 0
  public var crlf = 0
  public var cr = 0

  public init(lf: Int = 0, crlf: Int = 0, cr: Int = 0) {
    self.lf = lf
    self.crlf = crlf
    self.cr = cr
  }

  public func count(_ ending: EditorLineEnding) -> Int {
    switch ending {
    case .lf: lf
    case .crlf: crlf
    case .cr: cr
    }
  }

  /// More than one kind.
  public var isMixed: Bool { EditorLineEnding.allCases.filter { count($0) > 0 }.count > 1 }

  /// The commonest kind (LF on a tie, or with no line breaks at all).
  public var commonest: EditorLineEnding {
    EditorLineEnding.allCases.max { count($0) < count($1) || (count($0) == count($1) && $1 == .lf) }
      ?? .lf
  }

  /// The header's note: nil for LF (and for a text with no line breaks), the kind for
  /// one other kind, "Mixed" naming the kinds otherwise, commonest first.
  public var note: String? {
    if isMixed {
      let kinds = EditorLineEnding.allCases.filter { count($0) > 0 }
        .sorted { count($0) > count($1) }
        .map(\.rawValue)
      return "Mixed " + kinds.joined(separator: "/")
    }
    let only = commonest
    return only == .lf ? nil : only.rawValue
  }

  /// The endings to mark on their lines: in a mixed file, each one not the commonest;
  /// otherwise none (the header says it once).
  public var marked: Set<EditorLineEnding> {
    guard isMixed else { return [] }
    return Set(EditorLineEnding.allCases.filter { $0 != commonest && count($0) > 0 })
  }
}

/// One thing to mark over the text.
public enum EditorVisualMark: Equatable {
  /// A tab: drawn as a faint arrow across the space it takes, to the next 4-column stop.
  case tab(NSRange)
  /// A line ending that isn't the file's commonest (a mixed file only).
  case ending(NSRange, EditorLineEnding)
  /// A character that draws nothing (or nearly) and may change what the text means.
  case invisible(NSRange, EditorInvisible)
}

/// A character that draws nothing worth seeing: its short name for the mark, its
/// Unicode name for the tooltip.
public struct EditorInvisible: Equatable {
  public var code: unichar
  public var short: String
  public var name: String

  public var help: String { String(format: "U+%04X %@", code, name) }

  /// The odd ones: zero-width, a byte order mark away from the very start, direction
  /// marks, embeddings, overrides and isolates. Nil for anything else.
  public static func named(_ code: unichar, at offset: Int) -> EditorInvisible? {
    let names: (String, String)
    switch code {
    case 0x00AD: names = ("SHY", "SOFT HYPHEN")
    case 0x061C: names = ("ALM", "ARABIC LETTER MARK")
    case 0x180E: names = ("MVS", "MONGOLIAN VOWEL SEPARATOR")
    case 0x200B: names = ("ZWSP", "ZERO WIDTH SPACE")
    case 0x200C: names = ("ZWNJ", "ZERO WIDTH NON-JOINER")
    case 0x200D: names = ("ZWJ", "ZERO WIDTH JOINER")
    case 0x200E: names = ("LRM", "LEFT-TO-RIGHT MARK")
    case 0x200F: names = ("RLM", "RIGHT-TO-LEFT MARK")
    case 0x202A: names = ("LRE", "LEFT-TO-RIGHT EMBEDDING")
    case 0x202B: names = ("RLE", "RIGHT-TO-LEFT EMBEDDING")
    case 0x202C: names = ("PDF", "POP DIRECTIONAL FORMATTING")
    case 0x202D: names = ("LRO", "LEFT-TO-RIGHT OVERRIDE")
    case 0x202E: names = ("RLO", "RIGHT-TO-LEFT OVERRIDE")
    case 0x2060: names = ("WJ", "WORD JOINER")
    case 0x2061...0x2064: names = ("INV", "INVISIBLE OPERATOR")
    case 0x2066: names = ("LRI", "LEFT-TO-RIGHT ISOLATE")
    case 0x2067: names = ("RLI", "RIGHT-TO-LEFT ISOLATE")
    case 0x2068: names = ("FSI", "FIRST STRONG ISOLATE")
    case 0x2069: names = ("PDI", "POP DIRECTIONAL ISOLATE")
    case 0xFEFF where offset > 0: names = ("BOM", "BYTE ORDER MARK (ZERO WIDTH NO-BREAK SPACE)")
    default: return nil
    }
    return EditorInvisible(code: code, short: names.0, name: names.1)
  }
}

public enum EditorVisuals {
  /// Columns between tab stops, as everywhere in the editor.
  public static let tabWidth = 4

  /// Counts `text`'s line endings.
  public static func endings(_ text: NSString) -> EditorEndings {
    var endings = EditorEndings()
    let length = text.length
    var buffer = [unichar](repeating: 0, count: 4096)
    var start = 0
    var previousCR = false
    while start < length {
      let count = min(buffer.count, length - start)
      text.getCharacters(&buffer, range: NSRange(location: start, length: count))
      for index in 0..<count {
        let character = buffer[index]
        if character == 10 {
          if previousCR { endings.crlf += 1 } else { endings.lf += 1 }
          previousCR = false
        } else {
          if previousCR { endings.cr += 1 }
          previousCR = character == 13
        }
      }
      start += count
    }
    if previousCR { endings.cr += 1 }
    return endings
  }

  /// The marks for the characters of `range` (whole lines, ideally): its tabs, its odd
  /// invisible characters, and its line endings of the kinds in `endings`.
  public static func marks(
    _ text: NSString, in range: NSRange, endings marked: Set<EditorLineEnding>
  ) -> [EditorVisualMark] {
    let length = text.length
    let start = min(max(range.location, 0), length)
    let end = min(NSMaxRange(range), length)
    guard start < end else { return [] }
    var marks: [EditorVisualMark] = []
    var buffer = [unichar](repeating: 0, count: end - start)
    text.getCharacters(&buffer, range: NSRange(location: start, length: end - start))
    var index = 0
    while index < buffer.count {
      let offset = start + index
      let character = buffer[index]
      switch character {
      case 9:
        marks.append(.tab(NSRange(location: offset, length: 1)))
      case 13:
        // A CR whose LF lies past `range` is still a CRLF.
        let next = index + 1 < buffer.count ? buffer[index + 1] : (offset + 1 < length ? text.character(at: offset + 1) : 0)
        if next == 10 {
          if marked.contains(.crlf) { marks.append(.ending(NSRange(location: offset, length: 2), .crlf)) }
          index += 1
        } else if marked.contains(.cr) {
          marks.append(.ending(NSRange(location: offset, length: 1), .cr))
        }
      case 10:
        if marked.contains(.lf), offset == 0 || text.character(at: offset - 1) != 13 {
          marks.append(.ending(NSRange(location: offset, length: 1), .lf))
        }
      default:
        if let invisible = EditorInvisible.named(character, at: offset) {
          marks.append(.invisible(NSRange(location: offset, length: 1), invisible))
        }
      }
      index += 1
    }
    return marks
  }
}
