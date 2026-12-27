import Foundation
import MacsSharedCore
import Testing

/// `Place`: the Swift port of fx-microprotocol 6.14.0's `place::Place` (`docs/place.md`). The
/// lines and thresholds are the Rust tests' and the document's; keep them in step.
struct PlaceTests {
  private static let perth = Place(
    lat: -35.28100, lon: 149.128, accuracyM: 12, locality: "Canberra", region: "Australian Capital Territory",
    country: "Australia", timeZone: "Australia/Perth", at: "2026-11-27T22:41:07+08:00",
    sourceName: "iPhone 17 Pro")

  private static let paris = Place(
    lat: 48.8566, lon: 2.3522, accuracyM: 65, timeZone: "Europe/Paris",
    at: "2026-11-27T15:20:00+01:00")

  // MARK: The line

  @Test func thePreciseLineNamesTheCoordinatesTheTownsTheZoneAndTheSource() {
    #expect(
      Self.perth.line(level: .precise)
        == "[place: -35.28100, 149.12800 (±12 m); Canberra, Australian Capital Territory, Australia; time zone Australia/Perth; from the iPhone at 22:41+08:00]"
    )
  }

  @Test func aPlaceWithNoTownsLeavesThemOut() {
    #expect(
      Self.paris.line(level: .precise)
        == "[place: 48.85660, 2.35220 (±65 m); time zone Europe/Paris; from the iPhone at 15:20+01:00]"
    )
  }

  @Test func theTimeZoneLineHasNoCoordinates() {
    #expect(
      Self.perth.line(level: .timeZone)
        == "[place: time zone Australia/Perth; from the iPhone at 22:41+08:00]")
  }

  @Test func offHasNoLine() {
    #expect(Self.perth.line(level: .off) == nil)
  }

  @Test func theLinesOfAPlaceThatCannotBeKnown() {
    #expect(
      Place.goneLine(.stale, last: Self.perth)
        == "[place: no longer known; the iPhone last reported at 22:41+08:00]")
    #expect(Place.goneLine(.stale) == "[place: no longer known]")
    #expect(Place.goneLine(.off, last: Self.perth) == "[place: no longer shared]")
    #expect(Place.goneLine(.other) == "[place: no longer shared]")
  }

  @Test func aSourceOtherThanTheIPhoneIsNamedByItsDeviceOrItself() {
    var place = Self.perth
    place.source = "tablet"
    #expect(place.sourceLabel == "iPhone 17 Pro")
    place.sourceName = nil
    #expect(place.sourceLabel == "tablet")
  }

  @Test func textASourceSentCannotBreakOutOfTheLine() {
    var place = Self.perth
    place.locality = "Per\nth [x]"
    let line = place.line(level: .precise) ?? ""
    #expect(line.contains("Per th (x)"))
    #expect(!line.dropFirst().dropLast().contains("["))
    #expect(!line.contains("\n"))
    place.locality = String(repeating: "a", count: 200)
    #expect((place.line(level: .precise) ?? "").contains(String(repeating: "a", count: 80) + ","))
  }

  @Test func theClockKeepsTheOffsetAndTakesASpaceForTheT() {
    #expect(Place.clock("2026-11-27T22:41:07+08:00") == "22:41+08:00")
    #expect(Place.clock("2026-11-27 22:41:07Z") == "22:41Z")
    #expect(Place.clock("nonsense") == "nonsense")
  }

  // MARK: Validity

  @Test func aValidPlaceIsOnTheEarthWithAZoneAndAnOffsetTime() {
    #expect(Self.perth.isValid)
    #expect(Self.paris.isValid)
    var bad = Self.perth
    bad.lat = 91
    #expect(!bad.isValid)
    bad = Self.perth
    bad.lon = -181
    #expect(!bad.isValid)
    bad = Self.perth
    bad.lat = .nan
    #expect(!bad.isValid)
    bad = Self.perth
    bad.timeZone = "Australia/Per th"
    #expect(!bad.isValid)
    bad.timeZone = ""
    #expect(!bad.isValid)
    bad.timeZone = String(repeating: "a", count: 81)
    #expect(!bad.isValid)
    bad = Self.perth
    bad.at = "2026-11-27T22:41:07"
    #expect(!bad.isValid, "no offset")
    bad.at = "2026-11-27T22:41:07.5+08:00"
    #expect(!bad.isValid, "a fraction")
  }

  @Test func anEtcZoneWithASignIsZoneShaped() {
    var place = Self.perth
    place.timeZone = "Etc/GMT+8"
    #expect(place.isValid)
    place.at = "2026-11-27 22:41:07Z"
    #expect(place.isValid)
  }

  // MARK: Movement

  @Test func aMoveOverAHundredMetresOrAChangeOfTownOrZoneNeedsANewLine() {
    var near = Self.perth
    near.lat += 0.0005  // about 55 m
    #expect(!near.differs(from: Self.perth, level: .precise))
    var far = Self.perth
    far.lat += 0.002  // about 220 m
    #expect(far.differs(from: Self.perth, level: .precise))
    var town = Self.perth
    town.locality = "Queanbeyan"
    #expect(town.differs(from: Self.perth, level: .precise))
    #expect(!town.differs(from: Self.perth, level: .timeZone))
    #expect(Self.paris.differs(from: Self.perth, level: .timeZone))
    #expect(!Self.paris.differs(from: Self.perth, level: .off))
  }

  @Test func theDistanceIsGreatCircle() {
    #expect(Self.perth.movedMeters(from: Self.perth) == 0)
    let km = Self.perth.movedMeters(from: Self.paris) / 1000
    #expect(km > 16_000 && km < 18_000)
  }

  // MARK: The wire object

  @Test func aPlaceRoundTripsThroughItsWireObject() throws {
    let object = Self.perth.object
    #expect(object["accuracy_m"] as? Int == 12)
    #expect(object["time_zone"] as? String == "Australia/Perth")
    #expect(object["source_name"] as? String == "iPhone 17 Pro")
    #expect(Place(object: object) == Self.perth)
    #expect(Self.paris.object["locality"] == nil, "an unknown town is left out")
    #expect(Place(object: Self.paris.object) == Self.paris)
  }

  @Test func aPlaceMissingARequiredFieldOrWronglyTypedIsNil() {
    for key in ["lat", "lon", "accuracy_m", "time_zone", "at", "source"] {
      var object = Self.perth.object
      object[key] = nil
      #expect(Place(object: object) == nil, "\(key)")
    }
    var object = Self.perth.object
    object["accuracy_m"] = -1
    #expect(Place(object: object) == nil, "a negative accuracy")
    object["accuracy_m"] = 1.5
    #expect(Place(object: object) == nil, "a fractional accuracy")
    object["accuracy_m"] = true
    #expect(Place(object: object) == nil, "a boolean accuracy")
    object = Self.perth.object
    object["extra"] = "ignored"
    #expect(Place(object: object) == Self.perth)
  }

  @Test func theCodableFormUsesTheWireNames() throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.withoutEscapingSlashes]
    let data = try encoder.encode(Self.paris)
    let text = String(decoding: data, as: UTF8.self)
    #expect(text.contains("\"accuracy_m\":65"))
    #expect(text.contains("\"time_zone\":\"Europe/Paris\""))
    #expect(try JSONDecoder().decode(Place.self, from: data) == Self.paris)
  }

  // MARK: Levels and reasons

  @Test func theLevelsAreTheirWordsAndTheNarrowestWins() {
    #expect(PlaceLevel(word: "precise") == .precise)
    #expect(PlaceLevel(word: "time-zone") == .timeZone)
    #expect(PlaceLevel(word: "off") == .off)
    #expect(PlaceLevel(word: "exact") == nil)
    #expect(PlaceLevel.precise.narrowest(.timeZone) == .timeZone)
    #expect(PlaceLevel.timeZone.narrowest(.precise) == .timeZone)
    #expect(PlaceLevel.precise.narrowest(.off) == .off)
    #expect(PlaceLevel.precise.narrowest(.precise) == .precise)
  }

  @Test func anUnknownReasonForWithdrawingReadsOtherAndIsWrittenOff() {
    #expect(PlaceGone(wire: "stale") == .stale)
    #expect(PlaceGone(wire: "off") == .off)
    #expect(PlaceGone(wire: "moved") == .other)
    #expect(PlaceGone.other.wire == "off")
    #expect(PlaceGone.stale.wire == "stale")
  }
}
