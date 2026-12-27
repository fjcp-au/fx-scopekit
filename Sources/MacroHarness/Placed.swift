import Foundation
import MacsSharedCore

/// The `placed` note on a summary or a conversation item: where the harness put the agent when
/// it wasn't where its file said (`moved from tools/inner/notes.md: it is in a nested
/// microspace`). A free-text note from the harness's own state, shown as it is, so it is
/// untrusted like any text from a conversation's files.
enum HarnessPlacedNote {
  /// Longer than the 32 of a name: a note is a sentence.
  static let maxLength = 200

  /// The note in a decoded object: control characters dropped, cut to `maxLength`; nil when
  /// absent, not a string, or empty.
  static func from(_ object: [String: Any]) -> String? {
    UntrustedText.display(object["placed"] as? String, max: maxLength)
  }
}
