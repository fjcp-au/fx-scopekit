import Foundation

/// How a tool call ended, kept beside its transcript row (item 131708, `tool-result`'s
/// `output` since fx-microprotocol 7.20.0, or a replayed `tool_result` entry's `content`).
public struct CallResult: Equatable, Sendable {
  /// False for an error, a declined or interrupted call, or a non-zero exit.
  public var ok: Bool
  /// The one short line the live `tool-result` carries; empty for a replayed call.
  public var summary: String
  /// The text the model got, cut to its first and last bytes when long (the cut carries its
  /// own `[... N bytes left out ...]` marker); empty when none arrived.
  public var output: String
  /// The full length in bytes when `output` was cut; nil when it is whole.
  public var outputBytes: Int?

  public init(ok: Bool, summary: String = "", output: String = "", outputBytes: Int? = nil) {
    self.ok = ok
    self.summary = summary
    self.output = output
    self.outputBytes = outputBytes
  }
}

/// One tool call in full, for a pane or a sheet that sits outside the transcript: its name,
/// arguments, then its output, and how it ended. Built by `MicaTranscript.callDetail(forEntry:)`.
public struct CallDetail: Equatable, Sendable {
  /// The call's tool row.
  public var entryID: Int
  /// The call's display name, as its row says it (`RUN SHELL`).
  public var name: String
  /// The call's display arguments, as its row says them (`cargo test`).
  public var args: String
  /// The model's own arguments, when MICA sent them; nil from an older MICA.
  public var arguments: [String: MicaJSONValue]?
  /// The call has no result yet and its turn is on.
  public var running: Bool
  /// How it ended; nil while it runs, or when its result never came (a replay cut short).
  public var ok: Bool?
  /// The result's one-line summary; empty while it runs and for a replayed call.
  public var summary: String
  /// While it runs, its output so far; once it has ended, the result's text.
  public var output: String
  /// The full length in bytes when `output` is a cut result; nil when it is whole.
  public var outputBytes: Int?

  public init(
    entryID: Int, name: String, args: String, arguments: [String: MicaJSONValue]? = nil,
    running: Bool, ok: Bool? = nil, summary: String = "", output: String = "",
    outputBytes: Int? = nil
  ) {
    self.entryID = entryID
    self.name = name
    self.args = args
    self.arguments = arguments
    self.running = running
    self.ok = ok
    self.summary = summary
    self.output = output
    self.outputBytes = outputBytes
  }

  /// Said when the output is a cut result: `9,000 bytes in all; the middle is left out`, nil
  /// when it is whole or while it runs.
  public var cutNote: String? {
    guard !running, let bytes = outputBytes else { return nil }
    return "\(bytes.formatted(.number.grouping(.automatic))) bytes in all; the middle is left out"
  }

  /// The arguments as `key: value` lines, keys in order: a string whole, any other value as
  /// JSON. Empty when MICA sent none.
  public var argumentLines: [String] {
    guard let arguments else { return [] }
    return arguments.keys.sorted().map { "\($0): \(MicaReplay.text(arguments[$0]!))" }
  }
}
