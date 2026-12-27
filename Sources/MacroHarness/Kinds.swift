import Foundation

/// The session kinds a harness starts (its `hello.kinds`), and each kind's own traffic
/// beyond MICA's and the mover's (which ride as their own protocols' lines, whole).
public enum HarnessKind {
  /// One MICA for a microspace; its traffic is MicroProtocol's lines.
  public static let agent = "agent"
  /// The macromail mover for the macrospace, at `.`; its traffic is MamaProtocol's lines.
  public static let mover = "mover"
  /// A login shell on the harness's own pseudo-terminal (fx-macroharness 0.5.0); its
  /// traffic is `HarnessTerminalEvent` and `HarnessTerminalInput`.
  public static let terminal = "terminal"
  /// A read-only view of one file, for the human (fx-microprotocol 1.74.0's
  /// `docs/viewer-protocol.md`); its traffic is MicroProtocol's `ViewerEvent` and
  /// `ViewerInput`, and its summary carries the file's `path` and its `state`.
  public static let viewer = "viewer"
  /// A text editor on one file, for the human (fx-microprotocol 1.84.0's
  /// `docs/editor-protocol.md`); its traffic is MicroProtocol's `EditorEvent` and
  /// `EditorInput`, and its summary carries the file's `path`, its `state` (the editor
  /// protocol's) and whether edits wait to be saved (`unsaved`).
  public static let editor = "editor"
}

/// A terminal session's start payload (`{cwd?, rows?, cols?, env?}`, as JSON text; nil
/// when empty): `cwd` relative to the location, `rows` and `cols` its first size (the
/// harness's default is 24 by 80), `env` variables set over the harness's environment
/// for the shell (fx-macroharness 0.5.1; an empty one is left out).
public func harnessTerminalStartPayload(
  cwd: String? = nil, rows: Int? = nil, cols: Int? = nil, env: [String: String] = [:]
) -> String? {
  var object: [String: Any] = [:]
  if let cwd, cwd != "." { object["cwd"] = cwd }
  if let rows { object["rows"] = rows }
  if let cols { object["cols"] = cols }
  if !env.isEmpty { object["env"] = env }
  guard !object.isEmpty else { return nil }
  return HarnessJSON.line(object)
}

/// How a file opens beside an agent started on it (the start payload's `view`).
public enum HarnessFileView: String, Equatable, Sendable {
  case editor
  case viewer
}

/// An agent session's start payload (`{file?, view?}`, as JSON text; nil when empty), for
/// a new agent started on a file in one step (mitp 8.9.0, `StartFields::{file, view}`).
/// `file` is relative to the microspace, `/`-separated. MICA refuses one without the
/// other, so half a pair sends nothing.
public func harnessAgentStartPayload(file: String? = nil, view: HarnessFileView? = nil)
  -> String?
{
  guard let file, !file.isEmpty, let view else { return nil }
  return HarnessJSON.line(["file": file, "view": view.rawValue])
}

/// One line of a terminal session's traffic, to its watchers (an `event`'s payload).
public enum HarnessTerminalEvent: Equatable, Sendable {
  /// What the shell wrote to its terminal: bytes, which may end partway through a
  /// character or an escape sequence. A late watcher's first one redraws the terminal
  /// (it starts with `ESC c`).
  case output(Data)
  /// The terminal's size, and whether this watcher controls it: the starter gets one
  /// (in control) straight after `started`, every watcher one whenever the size or its
  /// controller changes, a late watcher one first thing.
  case size(rows: Int, cols: Int, control: Bool)
  /// A type this client doesn't know, or a known one without its fields: skipped.
  case unknown(type: String)

  /// The event in `payload` (an `event`'s payload, as JSON text); nil when it isn't a
  /// JSON object with a string `type`.
  public init?(payload: String) {
    guard let object = HarnessJSON.object(payload), let type = object["type"] as? String else {
      return nil
    }
    switch type {
    case "output":
      guard let text = object["data"] as? String, let data = Data(base64Encoded: text) else {
        self = .unknown(type: type)
        return
      }
      self = .output(data)
    case "size":
      let fields = HarnessMessage.Fields(object)
      guard let rows = fields.int("rows"), let cols = fields.int("cols") else {
        self = .unknown(type: type)
        return
      }
      self = .size(rows: rows, cols: cols, control: object["control"] as? Bool ?? false)
    default:
      self = .unknown(type: type)
    }
  }
}

/// One input to a terminal session, from a watcher (an `input`'s payload).
public enum HarnessTerminalInput: Equatable, Sendable {
  /// Keystrokes or a paste, from any watcher.
  case input(Data)
  /// Sizes the terminal; only the watcher in control may send it.
  case resize(rows: Int, cols: Int)
  /// Makes the sender the controller, sizing the terminal too when both are given.
  case takeControl(rows: Int?, cols: Int?)

  /// The payload as JSON text, for `HarnessRequest.input`.
  public var payload: String {
    switch self {
    case .input(let data):
      HarnessJSON.line(["type": "input", "data": data.base64EncodedString()])
    case .resize(let rows, let cols):
      HarnessJSON.line(["type": "resize", "rows": rows, "cols": cols])
    case .takeControl(let rows?, let cols?):
      HarnessJSON.line(["type": "take-control", "rows": rows, "cols": cols])
    case .takeControl:
      HarnessJSON.line(["type": "take-control"])
    }
  }
}

/// JSON helpers for the kinds' payloads.
enum HarnessJSON {
  static func line(_ object: [String: Any]) -> String {
    let data = try! JSONSerialization.data(
      withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    return String(decoding: data, as: UTF8.self)
  }

  static func object(_ text: String) -> [String: Any]? {
    guard let data = text.data(using: .utf8) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
  }
}
