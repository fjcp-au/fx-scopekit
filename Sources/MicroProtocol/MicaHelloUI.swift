import Foundation

/// The `ui` of MICA's `hello` (fx-microprotocol's `docs/slash-arguments.md`): the terminal UI's
/// settings, which a client that owns the prompt reads. It rides on `MicaMessage.hello` and is
/// kept as `MicaTranscript.helloUI`; `init(line:)` reads a raw hello line.
public struct MicaHelloUI: Equatable, Sendable {
  /// The slash commands' names (`completions`).
  public var completions: [String]
  /// A command's canonical name (no `/`) to the values its first argument takes. Left out of
  /// an older host's hello, so empty then. `current` heads the list of an agent command, and
  /// `rename` and `delete` have entries beside the long names.
  public var arguments: [String: [String]]

  public init(completions: [String] = [], arguments: [String: [String]] = [:]) {
    self.completions = completions
    self.arguments = arguments
  }

  /// Decodes the `ui` of a hello object; nil when it isn't a hello or has no `ui`. A
  /// malformed `arguments` entry is skipped, the others kept.
  public init?(object: [String: Any]) {
    guard object["type"] as? String == "hello", let ui = object["ui"] as? [String: Any] else {
      return nil
    }
    var arguments: [String: [String]] = [:]
    for (command, values) in ui["arguments"] as? [String: Any] ?? [:] {
      if let values = values as? [String] { arguments[command] = values }
    }
    self.init(completions: ui["completions"] as? [String] ?? [], arguments: arguments)
  }

  /// Decodes the `ui` of a hello line (JSON text).
  public init?(line: String) {
    guard let data = line.data(using: .utf8),
      let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    else { return nil }
    self.init(object: object)
  }

  /// The values the first argument of `command` takes (`/provider ` completes to these); empty
  /// for a command with no entry. A leading `/` on `command` is allowed.
  public func values(for command: String) -> [String] {
    arguments[command.hasPrefix("/") ? String(command.dropFirst()) : command] ?? []
  }

  /// The values of `command` that start with `typed`, ignoring case, in the host's order.
  public func completions(for command: String, startingWith typed: String) -> [String] {
    let all = values(for: command)
    return typed.isEmpty ? all : all.filter { $0.lowercased().hasPrefix(typed.lowercased()) }
  }
}
