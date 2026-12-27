import Foundation

/// The form of a conversation's working directory, and how it is shown (fx-microprotocol
/// 1.62.0, `docs/working-directory.md`): a path relative to the microspace root,
/// `/`-separated, no `.` or `..` parts, no leading or trailing `/`, and `.` for the root.
/// The one implementation of the display rule: MicroProtocol's `Workdir` calls it, for
/// the Mac and the phone alike.
public enum WorkdirForm {
  /// The microspace root's working directory.
  public static let root = "."

  /// The form of a relative path, `..` resolved lexically; nil when it is absolute or
  /// climbs above the root (confined to the microspace).
  public static func normalise(_ cwd: String) -> String? {
    guard !cwd.hasPrefix("/"), !cwd.contains("\0") else { return nil }
    var parts: [Substring] = []
    for part in cwd.split(separator: "/", omittingEmptySubsequences: false) {
      switch part {
      case "", ".": continue
      case "..":
        guard parts.popLast() != nil else { return nil }
      default: parts.append(part)
      }
    }
    return parts.isEmpty ? root : parts.joined(separator: "/")
  }

  /// How the AI and the human are shown it: `$/` at the root, `$/docs/` below. A value
  /// not in the form is shown as the root, never as a path above it.
  public static func shown(_ cwd: String) -> String {
    guard let below = normalise(cwd), below != root else { return "$/" }
    return "$/\(below)/"
  }
}
