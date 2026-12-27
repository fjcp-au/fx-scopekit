import Foundation

// What an `event`'s payload is, once and for all (code split D, piece 3). A session's
// `event`s carry MICA's lines, the shells' frames (`shell-*`) and, for a file session,
// the view's (`viewer-*`, `editor-*`): fx-macroharness keeps them apart by type, which
// never clash. Each app used to parse the payload as JSON to ask which, then again to
// read it.

/// One `event` payload, classified by its `type`.
public enum SessionFrame: Equatable, Sendable {
  /// A viewer's frame (`viewer-*`): a type this build doesn't know is `.unknown` inside.
  case viewer(ViewerEvent)
  /// An editor's frame (`editor-*`): a type this build doesn't know is `.unknown` inside.
  case editor(EditorEvent)
  /// A shell's frame (`shell-*`) this build reads.
  case shell(ShellEvent)
  /// A `shell-*` frame to skip: a newer type, or a known one without its fields. It is
  /// never MICA's, so it is not for the transcript.
  case shellSkipped(type: String)
  /// MICA's own line (or anything that isn't a JSON object with a `type`), as it came:
  /// read it with `MicaMessage(line:)`.
  case mica(String)

  /// Classifies `payload`. Cheap for MICA's lines, which are the most: they are not
  /// parsed unless they name one of the other families.
  public init(payload: String) {
    guard payload.contains("\"viewer-") || payload.contains("\"editor-")
      || payload.contains("\"shell-"),
      let data = payload.data(using: .utf8),
      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let type = object["type"] as? String
    else {
      self = .mica(payload)
      return
    }
    if type.hasPrefix("viewer-"), let event = ViewerEvent(object: object) {
      self = .viewer(event)
    } else if type.hasPrefix("editor-"), let event = EditorEvent(object: object) {
      self = .editor(event)
    } else if ShellEvent.isShellFrame(type: type) {
      if let event = ShellEvent(object: object) {
        self = .shell(event)
      } else {
        self = .shellSkipped(type: type)
      }
    } else {
      self = .mica(payload)
    }
  }

  /// A frame of the view (`viewer-*`, `editor-*`), as against MICA's lines and the
  /// shells' frames.
  public var isViewFrame: Bool {
    switch self {
    case .viewer, .editor: true
    case .shell, .shellSkipped, .mica: false
    }
  }

  /// A frame of a shell, one this build reads or one it skips.
  public var isShellFrame: Bool {
    switch self {
    case .shell, .shellSkipped: true
    case .viewer, .editor, .mica: false
    }
  }
}
