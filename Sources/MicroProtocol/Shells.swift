import Foundation

// A folder session's terminal, the watchers' side of it (fx-microprotocol 1.95.0,
// `docs/shells.md`, "The harness and its front ends"): the harness runs the session's
// shells and sends their frames in the session's `event`s, among MICA's lines, each
// naming its `shell`; a front end's go up in its `input`s. MICA's own `shell-*` lines
// (`shell-run` and the answers) are taken out of the stream, so no watcher sees them.

/// Who ran a command (`shell::Origin`): the agent's `run-shell`, a `$` line (the model
/// isn't told), or a `$$` line (it is).
public enum ShellOrigin: String, Equatable, Hashable, Sendable {
  case agent
  case human
  case humanShared = "human-shared"

  /// A newer origin reads as the agent's.
  public init(wire: String?) {
    self = wire.flatMap(Self.init(rawValue:)) ?? .agent
  }

  /// A `$` or `$$` line, the user's own.
  public var isHuman: Bool { self != .agent }
}

/// A frame from the harness about one of the session's shells.
public enum ShellEvent: Equatable, Sendable {
  /// The shell's terminal bytes, every byte in order, prompts and echoes too.
  case output(shell: String, data: Data)
  /// The terminal's size, and whether this watcher controls it (a terminal session's
  /// `size`): sent on attaching, then on every change.
  case size(shell: String, rows: Int, cols: Int, control: Bool)
  /// A command starts running: the transcript's row for it. `call` is the agent's tool
  /// call (its `tool-banner`'s), nil for a `$` or `$$` line.
  case command(shell: String, id: String, command: String, origin: ShellOrigin, call: String?)
  /// A command ended: its exit status (130 after a ^C), how long it ran, and where it
  /// ended, in `Workdir`'s form (nil when outside the microspace).
  case done(shell: String, id: String, status: Int, durationMs: Int, cwd: String?)

  /// Whether a frame of `type` is a shell's: one of these, or a newer one to skip.
  public static func isShellFrame(type: String) -> Bool { type.hasPrefix("shell-") }

  /// The frame in a decoded JSON object; nil when it isn't one of these (or lacks its
  /// fields).
  public init?(object: [String: Any]) {
    let f = MicaMessage.Fields(object)
    guard let type = f.string("type"), let shell = f.string("shell") else { return nil }
    switch type {
    case "shell-output":
      guard let text = f.string("data"), let data = Data(base64Encoded: text) else { return nil }
      self = .output(shell: shell, data: data)
    case "shell-size":
      guard let rows = f.int("rows"), let cols = f.int("cols") else { return nil }
      self = .size(shell: shell, rows: rows, cols: cols, control: f.bool("control") ?? false)
    case "shell-command":
      guard let id = f.string("id"), let command = f.string("command") else { return nil }
      self = .command(
        shell: shell, id: id, command: command, origin: ShellOrigin(wire: f.string("origin")),
        call: f.string("call"))
    case "shell-done":
      guard let id = f.string("id") else { return nil }
      self = .done(
        shell: shell, id: id, status: f.int("status") ?? 0, durationMs: f.int("duration_ms") ?? 0,
        cwd: f.string("cwd"))
    default: return nil
    }
  }

  /// The shell it's about.
  public var shell: String {
    switch self {
    case .output(let shell, _), .size(let shell, _, _, _), .command(let shell, _, _, _, _),
      .done(let shell, _, _, _, _):
      shell
    }
  }
}

/// A watcher's frame about the session's shells, in an `input`'s payload.
public enum ShellInput: Equatable, Sendable {
  /// Keys or a paste: to the terminal while a command runs, dropped when idle. A ^C is
  /// `\u{3}` here: the terminal turns it into the interrupt.
  case input(shell: String, data: Data)
  /// Sizes the terminal; only the watcher in control.
  case resize(shell: String, rows: Int, cols: Int)
  /// Makes the sender the one in control, sized `rows` by `cols` when both are given.
  case takeControl(shell: String, rows: Int? = nil, cols: Int? = nil)
  /// Opens the next sandboxed shell (refused past four), or with `sandboxed` false the
  /// unsandboxed shell `!` (refused when open).
  case open(sandboxed: Bool = true)
  /// Hangs a shell up; never shell `1`.
  case close(shell: String)
  /// Stops a command: a ^C to the command `id` of `shell`, which reaches a program that
  /// has put the terminal in raw mode (fx-microprotocol 6.1.0's `shell-stop`). It names the
  /// command, so a Stop that arrives as the command ends can't land on the next queued
  /// one: the harness does nothing, quietly, unless `id` is the shell's running command.
  /// Offer it only on a shell whose summary carries a `command` (`HarnessShell.canStop`),
  /// as an older harness refuses the input as unknown.
  case stop(shell: String, id: String)

  /// The frame as a JSON object.
  public var object: [String: Any] {
    switch self {
    case .input(let shell, let data):
      ["type": "shell-input", "shell": shell, "data": data.base64EncodedString()]
    case .resize(let shell, let rows, let cols):
      ["type": "shell-resize", "shell": shell, "rows": rows, "cols": cols]
    case .takeControl(let shell, let rows, let cols):
      if let rows, let cols {
        ["type": "shell-take-control", "shell": shell, "rows": rows, "cols": cols]
      } else {
        ["type": "shell-take-control", "shell": shell]
      }
    case .open(let sandboxed):
      sandboxed ? ["type": "shell-open"] : ["type": "shell-open", "sandboxed": false]
    case .close(let shell): ["type": "shell-close", "shell": shell]
    case .stop(let shell, let id): ["type": "shell-stop", "shell": shell, "id": id]
    }
  }

  /// The frame as written, without its newline.
  public var wireLine: String {
    let data = try! JSONSerialization.data(
      withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    return String(decoding: data, as: UTF8.self)
  }
}

/// One command in a folder session's terminal, as the transcript's row for it knows it:
/// a `$` or `$$` line's own row, or the agent's `run-shell` call's tool row. The row
/// leads to it in the terminal: its `shell`, and its `id` there.
public struct ShellRun: Equatable, Hashable, Sendable {
  public var shell: String
  public var id: String
  public var command: String
  public var origin: ShellOrigin
  public var call: String?
  /// Its exit status, once it ended.
  public var status: Int?
  /// How long it ran, once it ended.
  public var durationMs: Int?

  public init(
    shell: String, id: String, command: String, origin: ShellOrigin, call: String? = nil,
    status: Int? = nil, durationMs: Int? = nil
  ) {
    self.shell = shell
    self.id = id
    self.command = command
    self.origin = origin
    self.call = call
    self.status = status
    self.durationMs = durationMs
  }

  /// Still running.
  public var isRunning: Bool { status == nil }

  /// How long it ran, as the row says it: `4 ms`, `2.3 s`, `41 s`, `3m 5s`, `1h 2m`.
  public static func durationText(ms: Int) -> String {
    if ms < 1000 { return "\(ms) ms" }
    let seconds = Double(ms) / 1000
    if seconds < 10 { return String(format: "%.1f s", seconds) }
    let whole = Int(seconds.rounded(.down))
    if whole < 60 { return "\(whole) s" }
    if whole < 3600 { return "\(whole / 60)m \(whole % 60)s" }
    return "\(whole / 3600)h \((whole % 3600) / 60)m"
  }

  /// The shell's name as the row says it: `shell 2`, or `shell !` for the unsandboxed.
  public var shellLabel: String { "shell \(shell)" }
}
