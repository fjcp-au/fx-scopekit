#if canImport(Observation)
  import Foundation
  import Observation

  /// The caret's place and the selection, as the header shows them. Moved from
  /// fx-macroscope's `EditorPlaceViews.swift` (v1.96.0): the models only, the Mac's bar
  /// (`EditorJumpBar`, SwiftUI over AppKit) stays there.
  @MainActor
  @Observable
  public final class EditorCaret {
    public var position: EditorPlaces.Position?
    /// The text's line endings when they aren't all LF ("CRLF", "Mixed CRLF/LF"; v1.97.0).
    public var lineEndings: String?

    public init() {}
  }

  /// ⌘J's bar's state: a line, or a line and a column, to go to.
  @MainActor
  @Observable
  public final class EditorJump {
    /// ⌘J, checked against the menu bar with find's keys (macs's `EditorFindTests`).
    public static let key: Character = "j"

    public private(set) var isShown = false
    /// Bumped on each ⌘J, so a second one refocuses the field.
    public private(set) var focusRequest = 0
    public var entry = ""

    public init() {}

    /// The place typed, or nil while it isn't one.
    public var place: EditorPlace? { EditorPlaces.parseJump(entry) }
    /// Whether the field should say it's wrong: something typed that isn't a place.
    public var isInvalid: Bool { !entry.trimmingCharacters(in: .whitespaces).isEmpty && place == nil }

    public func show() {
      isShown = true
      focusRequest += 1
    }

    public func hide() {
      isShown = false
      entry = ""
    }
  }

#endif
