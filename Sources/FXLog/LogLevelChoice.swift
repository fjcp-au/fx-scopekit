import Foundation

/// An unknown level word, naming the value.
public struct UnknownLogLevel: Error, Equatable, CustomStringConvertible {
  public let value: String
  public var description: String {
    "unknown log level `\(value)`: use trace, debug, info, warning, error or critical"
  }
}

/// A program name that can't name a folder: empty, with a `/`, or starting with `.`.
public struct InvalidProgramName: Error, Equatable, CustomStringConvertible {
  public let value: String
  public var description: String { "not a program name: `\(value)`" }
}

extension LogLevel {
  /// Which level a program logs: `--log-level` beats the program's config key, which beats the default (info).
  ///
  /// - A flag or key that is nil, empty or only spaces is unset (arch's rule; mitp 8.15.1 matches).
  /// - An unknown word is an error at start, naming the value.
  public static func resolve(flag: String?, config: String?) throws -> LogLevel {
    for word in [flag, config] {
      guard let word, !word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
      guard let level = LogLevel(word: word) else { throw UnknownLogLevel(value: word) }
      return level
    }
    return .default
  }
}

/// Where a program's files go.
public enum LogFolder {
  /// Same rule as mitp's `log_dir`: not empty, no `/`, no leading `.`.
  public static func checked(_ program: String) throws -> String {
    if program.isEmpty || program.contains("/") || program.hasPrefix(".") {
      throw InvalidProgramName(value: program)
    }
    return program
  }

  /// The folder under a state directory, `<state>/fx-agents/logs/<program>/`.
  static func folder(state: URL, program: String) throws -> URL {
    state.appendingPathComponent("fx-agents/logs/\(try checked(program))", isDirectory: true)
  }

  #if os(macOS)
    /// On the Mac: `$XDG_STATE_HOME/fx-agents/logs/<program>/`, else `~/.local/state/fx-agents/logs/<program>/`.
    public static func mac(
      program: String,
      environment: [String: String] = ProcessInfo.processInfo.environment,
      home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws -> URL {
      let state: URL
      if let xdg = environment["XDG_STATE_HOME"], xdg.hasPrefix("/") {
        state = URL(fileURLWithPath: xdg, isDirectory: true)
      } else {
        state = home.appendingPathComponent(".local/state", isDirectory: true)
      }
      return try folder(state: state, program: program)
    }
  #endif

  /// On the iPhone: the app's `Documents/logs/<program>/`, so the Files app shows it.
  public static func documents(program: String, documents: URL) throws -> URL {
    documents.appendingPathComponent("logs/\(try checked(program))", isDirectory: true)
  }
}
