import Foundation

/// Date text for the transcript, from one formatter per (pattern, time zone) instead of one
/// per call. A front end that rebuilds its rows on each streamed chunk would otherwise build
/// a `DateFormatter` for every entry on every token. The text is the same as a fresh
/// formatter's: `en_US_POSIX`, the Gregorian calendar, the given zone.
public enum DateTextCache {
  private struct Key: Hashable {
    let pattern: String
    let timeZone: TimeZone
  }

  private nonisolated(unsafe) static var formatters: [Key: DateFormatter] = [:]
  private nonisolated(unsafe) static var calendars: [TimeZone: Calendar] = [:]
  private static let lock = NSLock()

  /// `date` as `pattern` (a `DateFormatter` pattern) reads in `timeZone`.
  public static func string(_ date: Date, pattern: String, in timeZone: TimeZone) -> String {
    lock.lock()
    defer { lock.unlock() }
    let key = Key(pattern: pattern, timeZone: timeZone)
    if let formatter = formatters[key] { return formatter.string(from: date) }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = timeZone
    formatter.dateFormat = pattern
    formatters[key] = formatter
    return formatter.string(from: date)
  }

  /// The Gregorian calendar in `timeZone`.
  public static func calendar(in timeZone: TimeZone) -> Calendar {
    lock.lock()
    defer { lock.unlock() }
    if let calendar = calendars[timeZone] { return calendar }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    calendars[timeZone] = calendar
    return calendar
  }

  /// How many formatters are kept (for tests).
  static func formatterCount(pattern: String) -> Int {
    lock.lock()
    defer { lock.unlock() }
    return formatters.keys.filter { $0.pattern == pattern }.count
  }
}
