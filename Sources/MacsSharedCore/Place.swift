import Foundation

/// How much of a place an agent may see: the `[agent] place` level of its config
/// (fx-microprotocol 6.14.0, `docs/place.md`). A Swift port of `place::PlaceLevel`.
public enum PlaceLevel: String, Equatable, Hashable, Sendable, CaseIterable {
  /// The coordinates, their accuracy, the town, region and country, and the time zone.
  case precise
  /// The time zone alone.
  case timeZone = "time-zone"
  /// Nothing: no `[place: …]` line is written.
  case off

  /// The level a config word names (`precise`, `time-zone`, `off`); nil for any other.
  public init?(word: String) { self.init(rawValue: word) }

  /// The narrower of two levels (`off`, then `time-zone`, then `precise`): the one that shows
  /// less. "The narrowest wins" where several readers set one.
  public func narrowest(_ other: PlaceLevel) -> PlaceLevel {
    other.rank < rank ? other : self
  }

  private var rank: Int {
    switch self {
    case .off: 0
    case .timeZone: 1
    case .precise: 2
    }
  }
}

/// Why a place can no longer be known: the `why` of a `place` request that carries no place.
/// A word this build doesn't know reads as `other`, as `place::PlaceGone` does.
public enum PlaceGone: Equatable, Hashable, Sendable {
  /// The source has not reported for too long: the last place is out of date.
  case stale
  /// The human stopped sharing it (or the source went away).
  case off
  /// A reason this build doesn't know.
  case other

  public init(wire: String) {
    switch wire {
    case "stale": self = .stale
    case "off": self = .off
    default: self = .other
    }
  }

  /// The word on the wire; `other` writes `off`, the reason that says least.
  public var wire: String { self == .stale ? "stale" : "off" }
}

/// Where the human is, as a source reported it (fx-microprotocol 6.14.0, `docs/place.md`): one
/// place, replaced by the next. A Swift port of `place::Place`, so every front end and the
/// phone's own agent write the `[place: …]` line exactly as MICA does; its cases are the Rust
/// tests' (`PlaceTests`), and `Place.line(level:)` and `movedMeters(from:)` are the two the
/// design names. `Codable` is for local storage only: the synthesised decoder does not check the
/// ranges; the wire goes through `init?(object:)`, which does.
public struct Place: Equatable, Hashable, Sendable, Codable {
  /// Degrees north (south is negative).
  public var lat: Double
  /// Degrees east (west is negative).
  public var lon: Double
  /// The radius, in metres, within which the source puts the place.
  public var accuracyM: Int
  /// The town or suburb.
  public var locality: String?
  /// The state or province.
  public var region: String?
  /// The country.
  public var country: String?
  /// The IANA time zone name there (`Australia/Perth`).
  public var timeZone: String
  /// When the source took it: an offset-aware date-time (`2026-11-27T22:41:07+08:00`).
  public var at: String
  /// What reported it: `iphone`, or a source this build doesn't know. The harness fills it
  /// in; a client's own word for it is ignored.
  public var source: String
  /// The device's model (`iPhone 17 Pro`), never the name the human gave it; nil when not known.
  public var sourceName: String?

  public init(
    lat: Double, lon: Double, accuracyM: Int, locality: String? = nil, region: String? = nil,
    country: String? = nil, timeZone: String, at: String, source: String = Place.sourceIPhone,
    sourceName: String? = nil
  ) {
    self.lat = lat
    self.lon = lon
    self.accuracyM = accuracyM
    self.locality = locality
    self.region = region
    self.country = country
    self.timeZone = timeZone
    self.at = at
    self.source = source
    self.sourceName = sourceName
  }

  private enum CodingKeys: String, CodingKey {
    case lat, lon, locality, region, country, at, source
    case accuracyM = "accuracy_m"
    case timeZone = "time_zone"
    case sourceName = "source_name"
  }

  // MARK: Constants

  /// The `source` of a place an iPhone reported (`place::SOURCE_IPHONE`).
  public static let sourceIPhone = "iphone"
  /// How a place note starts in a turn's context (`place::PLACE_NOTE_PREFIX`).
  public static let notePrefix = "[place: "
  /// The distance, in metres, past which a place counts as having moved and a new line is
  /// added to the context (`place::MOVED_M`).
  public static let movedThresholdMeters: Double = 100
  /// The most characters of a name (locality, region, country, device, zone) a line carries.
  public static let nameMax = 80
  /// The `hello` and `harness` feature `place` (`HELLO_FEATURE_PLACE`): a harness sends a place
  /// only to a MICA that names it, and maha offers it only to a client that names it.
  public static let feature = "place"

  private static let earthRadiusMeters = 6_371_000.0

  // MARK: Validity

  /// Whether the place is one a context may carry: the coordinates are on the Earth, the time
  /// zone has the shape of an IANA name, and the time is an offset-aware date-time.
  public var isValid: Bool {
    lat.isFinite && lon.isFinite && (-90.0...90.0).contains(lat) && (-180.0...180.0).contains(lon)
      && Self.isZoneShaped(timeZone) && Self.isDateTime(at)
  }

  /// Whether `zone` has the shape of an IANA time zone name (`Australia/Perth`, `Etc/GMT+8`):
  /// not a check that it exists.
  static func isZoneShaped(_ zone: String) -> Bool {
    let bytes = Array(zone.utf8)
    return !bytes.isEmpty && bytes.count <= nameMax
      && bytes.allSatisfy { b in
        (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)
          || b == UInt8(ascii: "_") || b == UInt8(ascii: "+") || b == UInt8(ascii: "-")
          || b == UInt8(ascii: "/")
      }
  }

  /// Whether `text` is an offset-aware date-time with no fraction of a second, `T` or a space
  /// between date and time, `Z` or `+hh:mm` after (`worker::is_date_time`).
  static func isDateTime(_ text: String) -> Bool {
    let b = Array(text.utf8)
    func digits(_ from: Int, _ to: Int) -> Bool {
      to <= b.count && b[from..<to].allSatisfy { $0 >= 0x30 && $0 <= 0x39 }
    }
    func number(_ from: Int) -> Int {
      guard digits(from, from + 2) else { return 99 }
      return Int(b[from] - 0x30) * 10 + Int(b[from + 1] - 0x30)
    }
    let offsetOK: Bool
    switch b.count {
    case 20: offsetOK = b[19] == UInt8(ascii: "Z")
    case 25:
      offsetOK =
        (b[19] == UInt8(ascii: "+") || b[19] == UInt8(ascii: "-")) && b[22] == UInt8(ascii: ":")
        && digits(20, 22) && digits(23, 25) && number(20) < 24 && number(23) < 60
    default: offsetOK = false
    }
    return offsetOK && digits(0, 4) && b[4] == UInt8(ascii: "-") && digits(5, 7)
      && b[7] == UInt8(ascii: "-") && digits(8, 10)
      && (b[10] == UInt8(ascii: "T") || b[10] == UInt8(ascii: " ")) && digits(11, 13)
      && b[13] == UInt8(ascii: ":") && digits(14, 16) && b[16] == UInt8(ascii: ":")
      && digits(17, 19) && (1...12).contains(number(5)) && (1...31).contains(number(8))
      && number(11) < 24 && number(14) < 60 && number(17) < 61
  }

  // MARK: Distance

  /// The great-circle distance, in metres, from `other` to this place.
  public func movedMeters(from other: Place) -> Double {
    let p1 = lat * .pi / 180
    let p2 = other.lat * .pi / 180
    let dp = p2 - p1
    let dl = (other.lon - lon) * .pi / 180
    let a = pow(sin(dp / 2), 2) + cos(p1) * cos(p2) * pow(sin(dl / 2), 2)
    return 2 * Self.earthRadiusMeters * asin(min(a.squareRoot(), 1))
  }

  /// Whether a context that last showed `shown` needs a new line for this place: it moved over
  /// `movedThresholdMeters`, or the locality or the time zone changed. (The other cases of a new line,
  /// the first message, a compaction, a switch of conversation, and a withdrawal, are the
  /// caller's.) At the `time-zone` level only the zone counts; at `off` there is no line, so
  /// nothing differs.
  public func differs(from shown: Place, level: PlaceLevel) -> Bool {
    if level == .off { return false }
    if timeZone != shown.timeZone { return true }
    switch level {
    case .off, .timeZone: return false
    case .precise:
      return locality != shown.locality || movedMeters(from: shown) > Self.movedThresholdMeters
    }
  }

  // MARK: The line

  /// The `[place: …]` line of a turn's context at `level`; nil at `off`. Every text a source
  /// sent goes through `clean`, so the line is one line and ends only at its own `]`:
  ///
  /// - `precise`: `[place: -35.28100, 149.12800 (±12 m); Canberra, Australian Capital Territory, Australia;
  ///   time zone Australia/Perth; from the iPhone at 22:41+08:00]` (the coordinates to five
  ///   decimals; the town, region and country as far as they are known)
  /// - `time-zone`: `[place: time zone Australia/Perth; from the iPhone at 22:41+08:00]`
  public func line(level: PlaceLevel) -> String? {
    let from = "from \(sourceLabel) at \(Self.clock(at))"
    switch level {
    case .off: return nil
    case .timeZone:
      return "\(Self.notePrefix)time zone \(Self.clean(timeZone)); \(from)]"
    case .precise:
      let named = [locality, region, country].compactMap { $0 }.filter { !$0.isEmpty }
        .map(Self.clean)
      let names = named.isEmpty ? "" : "; " + named.joined(separator: ", ")
      let coordinates = String(format: "%.5f, %.5f", lat, lon)
      return
        "\(Self.notePrefix)\(coordinates) (±\(accuracyM) m)\(names); time zone \(Self.clean(timeZone)); \(from)]"
    }
  }

  /// What the line calls the source: `the iPhone` for an iPhone, else the device's own name,
  /// else the `source` as sent (both cleaned).
  public var sourceLabel: String {
    if source == Self.sourceIPhone { return "the iPhone" }
    if let name = sourceName, !name.isEmpty { return Self.clean(name) }
    return Self.clean(source)
  }

  /// The `[place: …]` line for a place that can no longer be known, `last` being the place it
  /// was:
  ///
  /// - `stale`: `[place: no longer known; the iPhone last reported at 22:41+08:00]` (without
  ///   the last report's time when there is none)
  /// - `off` (and a reason this build doesn't know): `[place: no longer shared]`
  public static func goneLine(_ why: PlaceGone, last: Place? = nil) -> String {
    switch (why, last) {
    case (.stale, let last?):
      "\(notePrefix)no longer known; \(last.sourceLabel) last reported at \(clock(last.at))]"
    case (.stale, nil): "\(notePrefix)no longer known]"
    case (.off, _), (.other, _): "\(notePrefix)no longer shared]"
    }
  }

  /// The time of day and the offset of an offset-aware date-time, as a line shows them:
  /// `22:41+08:00` for `2026-11-27T22:41:07+08:00` (`Z` stays `Z`; a space for the `T`, as the
  /// audit log writes it, reads too). A text that is not one comes back cleaned.
  public static func clock(_ at: String) -> String {
    guard let split = at.firstIndex(where: { $0 == "T" || $0 == " " }) else { return clean(at) }
    let time = Array(at[at.index(after: split)...].utf8)
    guard time.count >= 5, time[2] == UInt8(ascii: ":"),
      time[0..<5].enumerated().allSatisfy({ $0.offset == 2 || ($0.element >= 0x30 && $0.element <= 0x39) })
    else { return clean(at) }
    let hm = String(decoding: time[0..<5], as: UTF8.self)
    let rest = time[5...]
    let offset =
      rest.firstIndex(where: { $0 == UInt8(ascii: "+") || $0 == UInt8(ascii: "-") || $0 == UInt8(ascii: "Z") })
      .map { String(decoding: rest[$0...], as: UTF8.self) } ?? ""
    return clean(hm + offset)
  }

  /// Text a source sent, made safe for the one line of a context: a control character (a
  /// newline too) becomes a space, `[` and `]` become `(` and `)`, and it is cut at `nameMax`
  /// characters, so it cannot end the line early or begin another (a forged `[now: …]`).
  public static func clean(_ text: String) -> String {
    var out = String.UnicodeScalarView()
    for scalar in text.unicodeScalars.prefix(nameMax) {
      switch scalar {
      case "[": out.append("(")
      case "]": out.append(")")
      default:
        out.append(scalar.properties.generalCategory == .control ? " " : scalar)
      }
    }
    return String(out)
  }

  // MARK: The wire

  /// The place as the `place` object of a `place` line: an optional field left out when absent,
  /// never null.
  public var object: [String: Any] {
    var object: [String: Any] = [
      "lat": lat, "lon": lon, "accuracy_m": accuracyM, "time_zone": timeZone, "at": at,
      "source": source,
    ]
    if let locality { object["locality"] = locality }
    if let region { object["region"] = region }
    if let country { object["country"] = country }
    if let sourceName { object["source_name"] = sourceName }
    return object
  }

  /// The place a `place` object holds; nil when a required field is missing or of the wrong
  /// kind (`lat`, `lon`, `accuracy_m`, `time_zone`, `at`, `source`). A field this build doesn't
  /// know is skipped. Does not check `isValid`.
  public init?(object: [String: Any]) {
    func double(_ key: String) -> Double? {
      guard let number = object[key] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID()
      else { return nil }
      return number.doubleValue
    }
    guard let lat = double("lat"), let lon = double("lon"), let accuracy = double("accuracy_m"),
      accuracy >= 0, accuracy <= Double(UInt32.max), accuracy == accuracy.rounded(),
      let timeZone = object["time_zone"] as? String, let at = object["at"] as? String,
      let source = object["source"] as? String
    else { return nil }
    self.init(
      lat: lat, lon: lon, accuracyM: Int(accuracy), locality: object["locality"] as? String,
      region: object["region"] as? String, country: object["country"] as? String,
      timeZone: timeZone, at: at, source: source, sourceName: object["source_name"] as? String)
  }
}
