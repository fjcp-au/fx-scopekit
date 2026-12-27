import Foundation
import Testing

@testable import MacsSharedCore

@Suite struct DateTextCacheTests {
  /// What a fresh formatter says, built the way the cache builds its own.
  private func fresh(_ date: Date, _ pattern: String, _ zone: TimeZone) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = zone
    formatter.dateFormat = pattern
    return formatter.string(from: date)
  }

  @Test func theTextIsTheSameAsAFreshFormattersAcrossZonesAndDaylightSavingChanges() throws {
    let zones = ["Australia/Melbourne", "America/New_York", "Asia/Kolkata", "UTC"]
      .compactMap(TimeZone.init(identifier:))
    // Melbourne's clocks go forward on 2026-10-04 and back on 2027-04-04; New York's on
    // 2026-03-08 and 2026-11-01. Each instant is asked for before, at and after a change.
    let base = Date(timeIntervalSince1970: 1_775_000_000)
    let instants = stride(from: -400, through: 400, by: 7).map { base + Double($0) * 86_400 }
    for pattern in ["yyyy-MM-dd HH:mm:ssxxx", "HH:mm", "EEE d MMM"] {
      for zone in zones {
        for date in instants {
          #expect(
            DateTextCache.string(date, pattern: pattern, in: zone) == fresh(date, pattern, zone))
          // asked twice: the second answer comes from the kept formatter
          #expect(
            DateTextCache.string(date, pattern: pattern, in: zone) == fresh(date, pattern, zone))
        }
      }
    }
  }

  @Test func oneFormatterIsKeptPerPatternAndZone() throws {
    let zone = try #require(TimeZone(identifier: "Pacific/Auckland"))
    let pattern = "yyyy 'kept once' HH:mm"
    #expect(DateTextCache.formatterCount(pattern: pattern) == 0)
    for offset in 0..<50 {
      let date = Date(timeIntervalSince1970: Double(offset) * 3_600)
      _ = DateTextCache.string(date, pattern: pattern, in: zone)
    }
    #expect(DateTextCache.formatterCount(pattern: pattern) == 1)
  }

  @Test func theCalendarIsGregorianInTheZone() throws {
    let zone = try #require(TimeZone(identifier: "Australia/Melbourne"))
    let calendar = DateTextCache.calendar(in: zone)
    #expect(calendar.identifier == .gregorian)
    #expect(calendar.timeZone == zone)
    #expect(DateTextCache.calendar(in: zone) == calendar)
  }
}
