import Foundation
import MacsSharedCore

/// A turn's context lines, as a front end reads them (fx-microprotocol 5.17.0,
/// `docs/turn-context.md`, "What a front end shows"): a Swift port of `microprotocol::context`'s
/// `notes` and `split_legacy`, so the Swift front ends read an entry exactly as the Rust ones
/// do. Its cases are the Rust tests' (`TurnContextTests`); keep the two in step.
public enum TurnContext {
  /// How the note after a cut-off turn starts, `[resumed: …]` (`resume::RESUMED_NOTE_PREFIX`).
  public static let resumedNotePrefix = "[resumed: "
  /// How the note after a `/restart` starts, `[restart: …]` (`context::RESTART_NOTE_PREFIX`).
  public static let restartNotePrefix = "[restart: "
  /// How the note of where the human is starts, `[place: …]` (fx-microprotocol 6.14.0,
  /// `place::PLACE_NOTE_PREFIX`); a front end shows it as a harness row.
  public static let placeNotePrefix = Place.notePrefix
  /// How the note of shells started again after a relaunch starts, `[shells resumed: label
  /// (command); …]` (fx-microprotocol 8.4.0); a front end shows it as a harness row.
  public static let shellsNotePrefix = "[shells resumed: "
  /// How a harness line starts in the model's `<turn-context>` block (`context::HARNESS_LINE_PREFIX`).
  /// A front end never sees it in an entry's `text` or `context`: it is added when the model's
  /// content is built.
  public static let harnessLinePrefix = "[harness: "

  /// The lines of a `context` to show under the message as a harness row: the `[resumed: …]`,
  /// `[restart: …]` and (since 6.14.0) `[place: …]` notes, in order. The routine lines (`[now: …]`, `[cwd: …]`,
  /// `[session: …]`, `[started by: …]`) stay hidden; the editor or viewer chip is read from the
  /// lines as before (`EditorContext`). A line that merely mentions a note is not one.
  public static func notes(_ context: String) -> [String] {
    lines(of: context).filter {
      ($0.hasPrefix(resumedNotePrefix) || $0.hasPrefix(restartNotePrefix)
        || $0.hasPrefix(placeNotePrefix) || $0.hasPrefix(shellsNotePrefix))
        && $0.hasSuffix("]")
    }
  }

  /// What MICA used to write after a human's text, before v4.3.0, when the `user` entry's
  /// `text` held the lines: a line that starts with one of these and ends with `]` (an editor
  /// block with selected text spans lines).
  private static let legacyLines = [
    "[session: ", "[file: ", "[now: ", "[viewer: ", "[editor: ", "[also open: ", "[started by: ",
    resumedNotePrefix, restartNotePrefix,
  ]

  /// A pre-v4.3.0 `user` entry's `text`, split into the words typed and the harness's lines it
  /// ended with: `(text, lines joined by newlines)`, or `(text, nil)` when it did not end that
  /// way. The lines end with `[cwd: $/…]` and are set off from the words by a blank line
  /// (`check\n\n[session: …]\n[now: …]\n[cwd: $/]`); an editor block with selected text spans
  /// lines, found by its `»]` end and walked back to the `[editor: ` line that opens it.
  public static func splitLegacy(_ text: String) -> (text: String, lines: String?) {
    let lines = text.components(separatedBy: "\n")
    let count = lines.count
    let turn = lines[count - 1]
    guard count >= 2, turn.hasPrefix("[cwd: $/"), turn.hasSuffix("]") else { return (text, nil) }
    var first = count - 1
    while first > 0 {
      let above = lines[first - 1]
      if legacyLines.contains(where: { above.hasPrefix($0) }) && above.hasSuffix("]") {
        first -= 1
      } else if above.hasSuffix("»]") {
        // an editor block with selected text: back to the line that opens it
        guard let opens = lines[..<(first - 1)].lastIndex(where: { $0.hasPrefix("[editor: ") })
        else { break }
        first = opens
      } else {
        break
      }
    }
    guard first != 0, lines[first - 1].isEmpty else { return (text, nil) }
    return (
      lines[..<(first - 1)].joined(separator: "\n"), lines[first...].joined(separator: "\n")
    )
  }

  /// What a transcript shows of a `user` entry.
  public struct Shown: Equatable, Sendable {
    /// The words typed (or, for a harness-origin entry, the harness's line); may be empty.
    public var text: String
    /// The editor or viewer chip's words, nil when the entry carried none.
    public var chip: String?
    /// The `[resumed: …]`, `[restart: …]` and `[place: …]` lines, to draw as a harness row each under the message.
    public var notes: [String]
  }

  /// A `user` entry as a transcript shows it, from its `text` and `context`. With a context
  /// (v4.3.0 on), `text` is the human's words alone and comes back as typed, whatever it ends
  /// with, and the chip and the notes are read from the context's lines. With none, the lines
  /// may still be inside `text` (an older entry): `splitLegacy` takes them off, and they are
  /// read the same way.
  public static func shown(message text: String, context: String?) -> Shown {
    if let context, !context.isEmpty { return shown(text, lines: context) }
    let split = splitLegacy(text)
    guard let lines = split.lines else { return Shown(text: text, chip: nil, notes: []) }
    return shown(split.text, lines: lines)
  }

  private static func shown(_ text: String, lines: String) -> Shown {
    Shown(text: text, chip: EditorContext.chip(inContext: withoutRoutine(lines)), notes: notes(lines))
  }

  /// The single lines that carry no chip, which may sit between the editor lines and the
  /// `[cwd: …]` line (a note, the time), or above them: left out, so the chip reading finds the
  /// editor or viewer block next to the turn line. Never a line inside an editor block's
  /// selected text, which may start with anything.
  private static let routinePrefixes = [
    "[session: ", "[file: ", "[now: ", "[started by: ", resumedNotePrefix, restartNotePrefix,
    placeNotePrefix, shellsNotePrefix,
  ]

  private static func withoutRoutine(_ lines: String) -> String {
    var kept: [String] = []
    var selecting = false
    for line in lines.components(separatedBy: "\n") {
      if selecting {
        kept.append(line)
        if line.hasSuffix("»]") { selecting = false }
        continue
      }
      if routinePrefixes.contains(where: { line.hasPrefix($0) }) && line.hasSuffix("]") { continue }
      // the selected text starts on the line after an editor header, as `chip(ofBlock:)` reads it
      if line.hasPrefix("[editor: ") && line.hasSuffix(" selected:") { selecting = true }
      kept.append(line)
    }
    return kept.joined(separator: "\n")
  }

  /// `context.lines()`: split at `\n`, a trailing `\r` of each dropped.
  private static func lines(of context: String) -> [String] {
    var lines = context.components(separatedBy: "\n")
    // Rust's `lines()` has no empty last line after a closing newline
    if lines.last == "" { lines.removeLast() }
    return lines.map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
  }
}
