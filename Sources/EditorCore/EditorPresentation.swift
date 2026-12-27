#if canImport(Observation)
  import Foundation
  import MicroProtocol
  import Observation

  /// What a strip over the text says: something waits, or the text is read only. Moved from
  /// fx-macroscope's `EditorViews.swift` so the phone says the same words; the strip that
  /// draws it stays each app's. The cases, the words and the symbol names (SF Symbols) are
  /// shared; colours and views are not.
  public enum EditorBanner: Equatable, Sendable {
    /// This view is a reader's: someone else writes.
    case reader
    /// The writer is merging: the reader waits.
    case readerMerging
    /// The file has gone from disk; the text is kept, and saving writes it back.
    case missing
    /// The last save failed: the message, and Save Again.
    case saveFailed(String)
    /// The file can be read here but not written: the rule.
    case readOnly(String)

    @MainActor
    public init?(_ editor: EditorDocument) {
      guard editor.hasText else { return nil }
      switch editor.state {
      case .merging where !editor.isWriter: self = .readerMerging
      case .missing: self = .missing
      case .saveFailed: self = .saveFailed(editor.detail.message ?? "The file couldn't be written.")
      case .readOnly: self = .readOnly(editor.detail.rule ?? editor.detail.message ?? "")
      default:
        guard editor.role == .reader else { return nil }
        self = .reader
      }
    }

    /// An SF Symbols name.
    public var symbol: String {
      switch self {
      case .reader: "eye"
      case .readerMerging: "arrow.triangle.merge"
      case .missing: "questionmark.folder"
      case .saveFailed: "exclamationmark.triangle.fill"
      case .readOnly: "lock"
      }
    }

    public var text: String {
      switch self {
      case .reader: "Another device or window is editing this file: this view is read only."
      case .readerMerging:
        "The file changed on disk while the writer's edits waited; the writer is merging."
      case .missing: "The file is gone from disk. Your text is kept; Save Again writes it back."
      case .saveFailed(let message): "The last save failed: \(message) Your edits are kept."
      case .readOnly: "The file can be read here but not written."
      }
    }

    /// The rule, under the text, for a read-only file.
    public var rule: String? {
      if case .readOnly(let rule) = self, !rule.isEmpty { return rule }
      return nil
    }

    public var offersSave: Bool { self == .missing || self.isSaveFailed }

    private var isSaveFailed: Bool {
      if case .saveFailed = self { return true }
      return false
    }
  }

  /// The words for the editor's states. Moved from fx-macroscope's `EditorViews.swift`.
  @MainActor
  public enum EditorPresentation {
    /// The header's quiet status.
    public static func status(_ editor: EditorDocument) -> String {
      switch editor.state {
      case nil: return ""
      case .merging: return editor.isWriter ? "Merge waiting" : "Merging"
      case .saveFailed: return "Not saved"
      case .readOnly: return "Read only"
      case .missing: return "Not on disk"
      default:
        guard editor.hasText else { return "" }
        if editor.role == .reader { return "Read only" }
        return editor.isUnsaved ? "Edited" : "Saved"
      }
    }

    /// What's wrong, where no text can be shown.
    public static func notice(_ state: EditorState, detail: ViewerDetail) -> (
      title: String, symbol: String, text: String
    ) {
      switch state {
      case .missing:
        return ("File not found", "questionmark.folder", detail.message ?? "There's no such file.")
      case .refused:
        return (
          "Not allowed", "hand.raised",
          detail.message ?? "The microspace's sandbox doesn't let the editor read this file."
        )
      case .readOnly:
        return ("Read only", "lock", detail.message ?? "The file can be read here but not written.")
      case .notText:
        return (
          "Not a text file", "doc.questionmark",
          detail.message ?? "The editor takes text; a viewer can show this file."
        )
      case .tooLarge:
        let size = detail.size.map(Self.size) ?? "too large"
        let cap = detail.cap.map(Self.size) ?? "the cap"
        return (
          "Too large to edit", "doc.badge.ellipsis",
          detail.message ?? "The file is \(size); the editor takes up to \(cap)."
        )
      case .saveFailed:
        return ("Save failed", "exclamationmark.triangle", detail.message ?? "")
      case .error, .ok, .merging:
        return ("Can't edit this file", "exclamationmark.triangle", detail.message ?? "")
      }
    }

    /// A size in bytes, as Finder words it (the same as each app's `ViewerPresentation.size`).
    public static func size(_ bytes: Int) -> String {
      ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    /// The disk's modification time, as a merge says it (RFC 3339), shown short.
    public static func time(_ modified: String) -> String {
      let parser = ISO8601DateFormatter()
      parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
      let date = parser.date(from: modified) ?? ISO8601DateFormatter().date(from: modified)
      guard let date else { return modified }
      return date.formatted(date: .omitted, time: .shortened)
    }
  }

  /// A merge's choices and the difference in hand, kept by the editor rather than by one
  /// view of it, so every window showing the merge agrees (fx-macroscope v1.98.0). A new
  /// merge starts afresh: everything yours, the first difference in hand.
  @MainActor
  @Observable
  public final class EditorMergeChoices {
    private var merge: EditorMerge?
    private var choices: [Int: EditorMerge.Choice] = [:]
    private var current = 0

    public init() {}

    /// The choices made in `merge` (none for a merge not yet touched).
    public func choices(in merge: EditorMerge) -> [Int: EditorMerge.Choice] {
      self.merge == merge ? choices : [:]
    }

    /// The difference in hand in `merge`.
    public func current(in merge: EditorMerge) -> Int { self.merge == merge ? current : 0 }

    public func set(_ choice: EditorMerge.Choice, at index: Int, in merge: EditorMerge) {
      follow(merge)
      choices[index] = choice
    }

    public func setCurrent(_ index: Int, in merge: EditorMerge) {
      follow(merge)
      current = index
    }

    private func follow(_ merge: EditorMerge) {
      guard self.merge != merge else { return }
      self.merge = merge
      choices = [:]
      current = 0
    }
  }

#endif
