import Foundation

/// What a log file's name says: when its first line was written, and in which offset.
///
/// - The name is `YYYY-MM-DD-HHMMSS+ZZZZ.log`, the local time of the file's first line with its offset.
/// - Everything that depends on a name reads the offset; never compare names as strings,
///   since writers in `+0800` and `+1100` share one folder.
public struct LogFileStamp: Equatable, Sendable {
  /// Files older than this many days are deleted.
  public static let keepDays = 30

  /// UTC epoch seconds of the first line.
  public let start: Int
  /// Seconds east of UTC, as the name writes it.
  public let offset: Int

  public init(start: Int, offset: Int) {
    self.start = start
    self.offset = offset
  }

  /// The name of the file whose first line is written at `time`.
  public static func fileName(for time: LogTime) -> String { time.stamp + ".log" }

  /// The time and offset in a file name; nil for `current.log` and anything else that isn't a log file's name.
  public init?(fileName: String) {
    guard fileName.hasSuffix(".log") else { return nil }
    let stem = Array(fileName.utf8.dropLast(4))
    guard let parsed = LogClock.parseStamp(stem) else { return nil }
    self.init(start: parsed.start, offset: parsed.offset)
  }

  /// The UTC epoch second of the next midnight in the file's own offset, when a writer starts a new file.
  public var nextMidnight: Int {
    let (days, _) = LogClock.floorDivMod(start + offset, LogClock.day)
    return (days + 1) * LogClock.day - offset
  }

  /// The file is older than `keepDays` at `now` (UTC epoch seconds).
  public func isExpired(at now: Int) -> Bool {
    start + Self.keepDays * LogClock.day < now
  }

  /// The file is older than `keepDays` at `now` and not held by `keepSince` (UTC epoch seconds, nil for
  /// none): a file is held when its next midnight, in its own offset, is after that time.
  public func isExpired(at now: Int, keepSince: Int?) -> Bool {
    guard isExpired(at: now) else { return false }
    guard let keepSince else { return true }
    return nextMidnight <= keepSince
  }

  /// The time in the text of a `KEEP-SINCE` file (item 003946): one line, trimmed, in the stamp form of a
  /// log file's name without `.log`. Nil for no file (`nil`), an empty one or one that doesn't parse, all
  /// of which mean the plain 30-day rule.
  public static func keepSince(text: String?) -> Int? {
    guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
      return nil
    }
    return LogClock.parseStamp(Array(trimmed.utf8))?.start
  }

  /// The names among `names` that are log files older than `keepDays` at `now`; any other name is left alone.
  public static func expired(_ names: [String], at now: Int) -> [String] {
    expired(names, at: now, keepSince: nil)
  }

  /// As `expired(_:at:)`, but a file whose next midnight is after `keepSince` is kept.
  public static func expired(_ names: [String], at now: Int, keepSince: Int?) -> [String] {
    names.filter { LogFileStamp(fileName: $0)?.isExpired(at: now, keepSince: keepSince) ?? false }
  }

  /// The open file has passed its midnight (in its own offset) or its size.
  public static func mustRotate(_ stamp: LogFileStamp?, size: Int, now: Int, maxBytes: Int) -> Bool {
    size >= maxBytes || (stamp.map { now >= $0.nextMidnight } ?? false)
  }
}
