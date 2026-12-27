import Foundation

/// The six levels of the suite's logs, least to most severe.
///
/// - The words are the ones a line carries, and the ones `--log-level` takes.
/// - Same levels as `microprotocol-log`'s `Level`.
public enum LogLevel: String, CaseIterable, Comparable, Sendable {
  case trace
  case debug
  case info
  case warning
  case error
  case critical

  /// What a program logs when nothing says otherwise.
  public static let `default`: LogLevel = .info

  /// The level a word names, ignoring case and surrounding spaces; nil for an unknown word.
  public init?(word: String) {
    let word = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard let level = LogLevel(rawValue: word) else { return nil }
    self = level
  }

  /// The lowercase word a line carries.
  public var word: String { rawValue }

  private var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }

  public static func < (a: LogLevel, b: LogLevel) -> Bool { a.rank < b.rank }
}
