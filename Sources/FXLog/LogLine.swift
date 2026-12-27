import Foundation

/// The line: `<time> <level> pid <pid> [agent <address>] <target>: <text>`.
///
/// - The same line as `microprotocol-log`; the fixture in the tests is a copy of its own.
/// - Lengths are UTF-8 bytes, not characters.
public enum LogLine {
  /// A line past this many bytes is cut.
  public static let maxBytes = 64 * 1024

  /// Bytes kept free for the cut note, `… (cut, N bytes)`.
  static let cutReserve = 40

  /// One line, without its line break.
  ///
  /// - `agent`: the agent's mail address, or its name when it has none; nil outside an agent's processes.
  /// - `target`: where in the code, e.g. a logger's category.
  /// - `text`: a line break in it is written `\n`, a carriage return `\r`.
  public static func format(
    time: LogTime, level: LogLevel, pid: Int, agent: String?, target: String, text: String
  ) -> String {
    var head = time.isoMillis + " " + level.word + " pid \(pid)"
    if let agent { head += " agent " + agent }
    head += " " + target + ": "
    var bytes = Array(head.utf8)
    bytes.reserveCapacity(bytes.count + text.utf8.count)
    for b in text.utf8 {
      switch b {
      case 0x0A: bytes.append(contentsOf: [0x5C, 0x6E])  // \n
      case 0x0D: bytes.append(contentsOf: [0x5C, 0x72])  // \r
      default: bytes.append(b)
      }
    }
    return cut(bytes)
  }

  /// A line past `maxBytes` keeps its first `maxBytes - 40` bytes (backed off to a character
  /// boundary) and ends `… (cut, N bytes)`, N being the bytes dropped.
  static func cut(_ bytes: [UInt8]) -> String {
    guard bytes.count > maxBytes else { return String(decoding: bytes, as: UTF8.self) }
    var kept = maxBytes - cutReserve
    // a UTF-8 continuation byte is 0b10xxxxxx: never start the dropped part on one
    while kept > 0, bytes[kept] & 0xC0 == 0x80 { kept -= 1 }
    let dropped = bytes.count - kept
    return String(decoding: bytes[..<kept], as: UTF8.self) + "… (cut, \(dropped) bytes)"
  }
}
