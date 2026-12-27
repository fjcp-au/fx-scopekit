import Foundation

/// An instant with the UTC offset it is written in, whatever zone the machine is in.
///
/// - `epoch`: UTC seconds; `millis`: 0...999; `offset`: seconds east of UTC.
/// - The calendar maths is here, so a time in `+0800` reads the same on a machine in `+1100`.
public struct LogTime: Equatable, Sendable {
  public let epoch: Int
  public let millis: Int
  public let offset: Int

  public init(epoch: Int, millis: Int = 0, offset: Int) {
    self.epoch = epoch
    self.millis = millis
    self.offset = offset
  }

  /// The instant `date`, in `offset` (default: the machine's zone then).
  public init(date: Date, offset: Int? = nil) {
    let whole = date.timeIntervalSince1970.rounded(.down)
    self.epoch = Int(whole)
    self.millis = min(999, max(0, Int((date.timeIntervalSince1970 - whole) * 1000)))
    self.offset = offset ?? TimeZone.current.secondsFromGMT(for: date)
  }

  /// The calendar fields in the offset.
  public var fields: (year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int) {
    let local = epoch + offset
    let (days, secs) = LogClock.floorDivMod(local, LogClock.day)
    let (y, m, d) = LogClock.civil(fromDays: days)
    return (y, m, d, secs / 3600, secs % 3600 / 60, secs % 60)
  }

  /// `2026-12-05T00:12:03.481+08:00`
  public var isoMillis: String {
    let f = fields
    return "\(LogClock.pad(f.year, 4))-\(LogClock.pad(f.month, 2))-\(LogClock.pad(f.day, 2))"
      + "T\(LogClock.pad(f.hour, 2)):\(LogClock.pad(f.minute, 2)):\(LogClock.pad(f.second, 2))"
      + ".\(LogClock.pad(millis, 3))\(LogClock.offsetText(offset, colon: true))"
  }

  /// `2026-12-05-000012+0800`, the stem of a log file's name.
  public var stamp: String {
    let f = fields
    return "\(LogClock.pad(f.year, 4))-\(LogClock.pad(f.month, 2))-\(LogClock.pad(f.day, 2))"
      + "-\(LogClock.pad(f.hour, 2))\(LogClock.pad(f.minute, 2))\(LogClock.pad(f.second, 2))"
      + LogClock.offsetText(offset, colon: false)
  }

  /// A time written `2026-12-05T00:12:03.481+08:00` (the millis optional), read in its own offset.
  public init?(iso: String) {
    let c = Array(iso.utf8)
    // YYYY-MM-DDTHH:MM:SS, then optional .mmm, then ±HH:MM
    guard c.count >= 25 else { return nil }
    let tail = c.count - 6
    guard c[10] == UInt8(ascii: "T"), c[tail] == UInt8(ascii: "+") || c[tail] == UInt8(ascii: "-"),
      c[tail + 3] == UInt8(ascii: ":"), c[4] == UInt8(ascii: "-"), c[7] == UInt8(ascii: "-"),
      c[13] == UInt8(ascii: ":"), c[16] == UInt8(ascii: ":")
    else { return nil }
    var millis = 0
    if tail > 19 {
      guard tail == 23, c[19] == UInt8(ascii: "."), let m = LogClock.number(c, 20..<23) else { return nil }
      millis = m
    }
    let stamp =
      Array(c[0..<10]) + [UInt8(ascii: "-")] + Array(c[11..<13]) + Array(c[14..<16]) + Array(c[17..<19])
      + [c[tail]] + Array(c[(tail + 1)..<(tail + 3)]) + Array(c[(tail + 4)..<(tail + 6)])
    guard let parsed = LogClock.parseStamp(stamp) else { return nil }
    self.init(epoch: parsed.start, millis: millis, offset: parsed.offset)
  }
}

/// Calendar and number helpers; no dependency on the machine's zone.
enum LogClock {
  static let day = 86_400

  static func pad(_ n: Int, _ width: Int) -> String {
    let s = String(n)
    return String(repeating: "0", count: max(0, width - s.count)) + s
  }

  static func offsetText(_ offset: Int, colon: Bool) -> String {
    let a = abs(offset)
    return (offset < 0 ? "-" : "+") + pad(a / 3600, 2) + (colon ? ":" : "") + pad(a % 3600 / 60, 2)
  }

  /// Floor division and the non-negative remainder.
  static func floorDivMod(_ a: Int, _ b: Int) -> (Int, Int) {
    var q = a / b
    var r = a % b
    if r < 0 {
      q -= 1
      r += b
    }
    return (q, r)
  }

  /// Days since 1970-01-01 of a civil date (proleptic Gregorian).
  static func days(year: Int, month: Int, day: Int) -> Int {
    let y = month <= 2 ? year - 1 : year
    let era = (y >= 0 ? y : y - 399) / 400
    let yoe = y - era * 400
    let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    return era * 146_097 + doe - 719_468
  }

  /// The civil date of a day count since 1970-01-01.
  static func civil(fromDays z0: Int) -> (Int, Int, Int) {
    let z = z0 + 719_468
    let era = (z >= 0 ? z : z - 146_096) / 146_097
    let doe = z - era * 146_097
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
    let mp = (5 * doy + 2) / 153
    let d = doy - (153 * mp + 2) / 5 + 1
    let m = mp < 10 ? mp + 3 : mp - 9
    return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, d)
  }

  static func daysIn(month: Int, year: Int) -> Int {
    switch month {
    case 2: return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
    case 4, 6, 9, 11: return 30
    default: return 31
    }
  }

  /// The digits in `c[range]` as a number, nil if any byte is not a digit.
  static func number(_ c: [UInt8], _ range: Range<Int>) -> Int? {
    guard range.lowerBound >= 0, range.upperBound <= c.count else { return nil }
    var n = 0
    for b in c[range] {
      guard b >= 48, b <= 57 else { return nil }
      n = n * 10 + Int(b - 48)
    }
    return n
  }

  /// `YYYY-MM-DD-HHMMSS±ZZZZ` as the UTC epoch of its first line and its offset; nil if it isn't one.
  static func parseStamp(_ b: [UInt8]) -> (start: Int, offset: Int)? {
    guard b.count == 22, b[4] == 45, b[7] == 45, b[10] == 45, b[17] == 43 || b[17] == 45,
      let year = number(b, 0..<4), let month = number(b, 5..<7), let day = number(b, 8..<10),
      let hour = number(b, 11..<13), let minute = number(b, 13..<15), let second = number(b, 15..<17),
      let oh = number(b, 18..<20), let om = number(b, 20..<22),
      (1...12).contains(month), day >= 1, day <= daysIn(month: month, year: year),
      hour < 24, minute < 60, second < 60, om < 60
    else { return nil }
    let offset = (b[17] == 45 ? -1 : 1) * (oh * 3600 + om * 60)
    let local = days(year: year, month: month, day: day) * Self.day + hour * 3600 + minute * 60 + second
    return (local - offset, offset)
  }
}
