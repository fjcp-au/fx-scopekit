import Foundation

/// A session proxy's `net:` report, as MICA's harness notice carries it: `[net: allowed
/// host:port]`, `[net: DENIED host:port --- why]` (the why names the rule to add),
/// `[net: proxy: …]`, and a run's count line, the same text and ` × N` (fx-microharness
/// 715a579). Drawn as a quiet secondary line beside the tool rows rather than a full
/// notice (backlog: show network access like a tool); a denial stays red.
public struct NetNotice: Equatable, Sendable {
  /// The report without the notice's brackets: `net: allowed example.com:443 × 3`.
  public let line: String

  /// Nil unless `text` is a `net:` report, bracketed or not.
  public init?(_ text: String) {
    var line = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if line.hasPrefix("["), line.hasSuffix("]") { line = String(line.dropFirst().dropLast()) }
    guard line.hasPrefix("net: ") else { return nil }
    self.line = line
  }

  /// A denial or a proxy failure: by MICA's stated severity when it gave one, else (a
  /// replay, an older MICA) by the report's own word.
  public func isProblem(severity: String?) -> Bool {
    if let severity { return severity == "warning" || severity == "error" }
    return line.hasPrefix("net: DENIED") || line.hasPrefix("net: proxy:")
  }
}
