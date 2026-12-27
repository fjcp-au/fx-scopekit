import Foundation

/// The suite's one capitalisation style for UI labels
/// (`fx-agents-arch/docs/ui-label-capitalization.md`, backlog 133553): title style for what
/// you act on or that names a place, sentence style for what describes or reports,
/// identifiers as they are. These helpers serve the status-line parts built from data (a
/// tier, an unknown window's name), where the words are not literals in the code.
public enum LabelCase {
  /// `text` in sentence style: its first word capitalised, when that word is plain
  /// lowercase letters (`large` → `Large`, `some new window` → `Some new window`). A first
  /// word that is an identifier, anything with a hyphen, slash, dot, digit or other
  /// non-letter (`claude-code-opus`, `arch/comms`, `5-hour`, `v1.2`), or that already has
  /// a capital (`macOS`, `Weekly`), is left alone, as is the rest of the text.
  public static func sentence(_ text: String) -> String {
    let first = text.prefix { $0 != " " }
    guard !first.isEmpty, first.allSatisfy({ $0.isLetter && $0.isLowercase }),
      let initial = first.first
    else { return text }
    return String(initial).uppercased() + text.dropFirst()
  }
}
