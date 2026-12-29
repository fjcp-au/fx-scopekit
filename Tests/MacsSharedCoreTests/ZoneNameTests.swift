import Foundation
import Testing

@testable import MacsSharedCore

@Suite struct ZoneNameTests {
  @Test func aCityIsTheLastPartOfTheIdentifier() {
    #expect(zoneCity(TimeZone(identifier: "Australia/Sydney")!) == "Sydney")
    #expect(zoneCity(TimeZone(identifier: "America/New_York")!) == "New York")
  }

  @Test func aZoneWithNoCityIsItsIdentifier() {
    #expect(zoneCity(TimeZone(identifier: "GMT")!) == TimeZone(identifier: "GMT")!.identifier)
    #expect(zoneTag(TimeZone(identifier: "GMT")!) == TimeZone(identifier: "GMT")!.identifier)
  }

  @Test func theTagIsTheFirstThreeLettersInCapitals() {
    #expect(zoneTag(TimeZone(identifier: "Australia/Sydney")!) == "SYD")
    #expect(zoneTag(TimeZone(identifier: "America/New_York")!) == "NEW")
  }

  @Test func theRowDefaultsToTheDeviceZone() {
    let at = Date(timeIntervalSince1970: 1_794_390_000)
    let spend = UsageSpend(
      source: "claude-subscription", fetchedAt: at, enabled: true, used: nil, capped: nil,
      limit: nil, balance: nil, severity: nil, limitHit: nil, failedAt: nil, error: nil)
    let row = ExtraUsageRow.make(spend: spend, now: at.addingTimeInterval(7200))
    let expected = ExtraUsageRow.make(
      spend: spend, now: at.addingTimeInterval(7200), timeZone: .current)
    #expect(row.asOf == expected.asOf)
    #expect(row.asOf?.hasSuffix(zoneTag(.current)) == true)
  }
}
