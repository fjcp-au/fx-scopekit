import Foundation

/// Splits a byte stream into lines. Bytes arrive in arbitrary chunks; a line is complete at
/// its `\n`. Splitting on that byte never cuts a UTF-8 sequence (continuation bytes are all
/// 0x80 and up), so each complete line decodes whole. A trailing `\r` is dropped.
public struct LineFramer: Sendable {
  private var pending = Data()

  public init() {}

  /// The lines `chunk` completes, in order.
  public mutating func append(_ chunk: Data) -> [String] {
    pending.append(chunk)
    var lines: [String] = []
    while let newline = pending.firstIndex(of: 0x0A) {
      lines.append(Self.text(pending[pending.startIndex..<newline]))
      pending.removeSubrange(pending.startIndex...newline)
    }
    return lines
  }

  /// The unterminated tail at end of stream, if any.
  public mutating func finish() -> String? {
    defer { pending.removeAll() }
    return pending.isEmpty ? nil : Self.text(pending)
  }

  private static func text(_ bytes: Data) -> String {
    var bytes = bytes
    if bytes.last == 0x0D { bytes.removeLast() }
    return String(decoding: bytes, as: UTF8.self)
  }
}

public enum ANSI {
  /// `text` without terminal escape sequences (CSI, OSC, two-byte escapes) and without the
  /// `\x01`/`\x02` markers readline wraps them in — MICA's coloured startup lines, a
  /// command's coloured output.
  public static func stripped(_ text: String) -> String {
    guard text.contains("\u{1B}") || text.contains("\u{01}") || text.contains("\u{02}") else {
      return text
    }
    return text.replacing(escape, with: "").replacing(/[\x01\x02]/, with: "")
  }

  nonisolated(unsafe) private static let escape =
    /\x1B(?:\[[0-?]*[ -\/]*[@-~]|\][^\x07\x1B]*(?:\x07|\x1B\\)|[@-Z\\-_])/
}
