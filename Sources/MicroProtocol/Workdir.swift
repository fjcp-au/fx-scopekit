import Foundation
import MacsSharedCore

/// A conversation's working directory (fx-microprotocol 1.62.0, `docs/working-directory.md`):
/// a path relative to the microspace root, kept in `meta.json` as `cwd` and sent as
/// `cwd-changed`. One form for every repo: `/`-separated, no `.` or `..` parts, no leading
/// or trailing `/`, and `.` for the root itself. A port of `microprotocol::workdir`, so
/// MACS reads, judges and shows it exactly as the harness does. The form and the display
/// rule are MacsSharedCore's `WorkdirForm` (shared with the phone); this adds what only
/// the Mac needs.
public enum Workdir {
  /// The microspace root's working directory.
  public static let root = WorkdirForm.root
  /// Its key in `meta.json`.
  public static let metaKey = "cwd"

  /// The form of a relative path, `..` resolved lexically; nil when it is absolute or
  /// climbs above the root (confined to the microspace).
  public static func normalise(_ cwd: String) -> String? { WorkdirForm.normalise(cwd) }

  /// An absolute directory (a shell's final `pwd -P`) as a working directory under
  /// `root`; nil when it is outside. Compared by path components, lexically, so
  /// canonicalise both paths or neither (macOS's `/var` is `/private/var`).
  public static func relative(root: String, dir: String) -> String? {
    let rootParts = components(root)
    let dirParts = components(dir)
    guard root.hasPrefix("/"), dir.hasPrefix("/"), dirParts.starts(with: rootParts) else {
      return nil
    }
    return normalise(dirParts.dropFirst(rootParts.count).joined(separator: "/"))
  }

  /// The absolute directory a working directory names under `root`. One not in the form
  /// names the root: a path never leaves the microspace.
  public static func resolve(root: String, _ cwd: String) -> String {
    guard let below = normalise(cwd), below != Self.root else { return root }
    return root.hasSuffix("/") ? root + below : root + "/" + below
  }

  /// How the AI and the human are shown it: `$/` at the root, `$/docs/` below.
  public static func shown(_ cwd: String) -> String { WorkdirForm.shown(cwd) }

  /// A human message as the conversation record keeps it, without the harness's turn
  /// line: `"<text>\n\n[cwd: $/docs/]"` is what the model saw (fx-agents-arch's "Decided
  /// in the build"), and scopes hide the line when they replay. The `[session: ...]`
  /// line MICA puts above it on a session's first message (and after a provider change)
  /// goes too: `"<text>\n\n[session: ...]\n[cwd: $/]"`. Text without a turn line is
  /// returned as it is.
  ///
  /// A file session's message may carry the file's line, `[file: $/docs/notes.md]`
  /// (fx-microharness 2.1.1), straight above the turn line; that goes too. So does the
  /// time line, `[now: 2026-11-18 23:41:07+11:00 (Wed)]`, directly above the turn line
  /// (below the file line and any editor block).
  public static func withoutTurnLine(_ text: String) -> String {
    let base = withoutNowLine(text) ?? text
    guard let stripped = withoutFileLine(base) else {
      let result = withoutTurnLineOnly(base)
      return result == base ? text : result
    }
    let result = withoutTurnLineOnly(stripped)
    // not the harness's lines after all: the text as it came
    return result == stripped ? text : result
  }

  /// The text without the `[file: $/path]` line that sits straight above the turn line
  /// (so the turn line stays last); nil when there is none.
  static func withoutFileLine(_ text: String) -> String? {
    withoutLineAboveTurn(text, prefix: fileLinePrefix)
  }

  /// The text without the `[now: …]` line that sits straight above the turn line (so
  /// the turn line stays last); nil when there is none.
  static func withoutNowLine(_ text: String) -> String? {
    withoutLineAboveTurn(text, prefix: nowLinePrefix)
  }

  private static func withoutLineAboveTurn(_ text: String, prefix: String) -> String? {
    guard text.hasSuffix("]"), let cwd = text.range(of: turnLinePrefix, options: .backwards),
      !text[cwd.upperBound...].contains("\n")
    else { return nil }
    let before = text[..<cwd.lowerBound]
    guard before.hasSuffix("]"),
      let line = before.range(of: prefix, options: .backwards),
      !before[line.upperBound...].contains("\n")
    else { return nil }
    return String(before[..<line.lowerBound]) + String(text[cwd.lowerBound...])
  }

  private static func withoutTurnLineOnly(_ text: String) -> String {
    guard text.hasSuffix("]"), let range = text.range(of: turnLinePrefix, options: .backwards),
      !text[range.upperBound...].contains("\n")
    else { return text }
    let before = text[..<range.lowerBound]
    if before.hasSuffix("\n") { return String(before.dropLast()) }
    // A lone "\n[cwd: ...]": only a session line above it makes it the turn line.
    guard let session = before.range(of: sessionLinePrefix, options: .backwards),
      !before[session.upperBound...].contains("\n"), before.hasSuffix("]")
    else { return text }
    return String(before[..<session.lowerBound])
  }

  /// What starts the turn line, after the human's text (or after a session line).
  static let turnLinePrefix = "\n[cwd: $/"
  /// What starts a file session's file line, above the turn line.
  static let fileLinePrefix = "\n[file: $/"
  /// What starts the time line, directly above the turn line.
  static let nowLinePrefix = "\n[now: "
  /// What starts the session line above a turn line.
  static let sessionLinePrefix = "\n\n[session: "

  private static func components(_ path: String) -> [Substring] {
    path.split(separator: "/").filter { $0 != "." }
  }
}
