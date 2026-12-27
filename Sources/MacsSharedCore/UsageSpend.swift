import Foundation

// The account's extra usage on the wire (fx-microprotocol 6.9.0, `docs/usage-limits.md`, "The
// extra-usage spend"): `usage-spend`, a last-value event beside `usage-limits`, and the money it
// carries. Foundation only, so MicroProtocol's `MicaMessage` (a session's event) and
// MacroHarness's `HarnessMessage` (the harness's account-wide line) decode it alike, and the
// phone and the Mac draw the one `ExtraUsageRow`.

/// An amount of money as the wire writes it: an integer of minor units, its ISO 4217 currency and
/// the exponent that makes them major units (`541`, `USD`, `2` is US$5.41). Never a float, and
/// never an amount without its currency.
public struct Money: Equatable, Hashable, Sendable {
  public var amountMinor: Int
  public var currency: String
  public var exponent: Int

  public init(amountMinor: Int, currency: String, exponent: Int) {
    self.amountMinor = amountMinor
    self.currency = currency
    self.exponent = exponent
  }

  /// The largest exponent `display` and `units` work with: 10^18 still fits an `Int`'s range of
  /// powers the way mitp's `Money::display` takes it. Past it a reader still holds the money
  /// (another writer may send one) and `display` shows the raw units.
  public static let displayExponentMax = 18

  /// A money in a decoded JSON object (`amount_minor`, `currency`, `exponent`); nil when any of
  /// the three is missing, of the wrong type, an empty currency, or a negative exponent. A reader
  /// guards what it is given, whatever the writer checked.
  public init?(object: Any?) {
    guard let object = object as? [String: Any],
      let amount = UsageSpendJSON.integer(object["amount_minor"]),
      let currency = object["currency"] as? String, !currency.isEmpty,
      let exponent = UsageSpendJSON.integer(object["exponent"]), exponent >= 0
    else { return nil }
    self.init(amountMinor: amount, currency: currency, exponent: exponent)
  }

  /// The money's words for a person: `US$5.41`, `-US$0.05`, `JPY 500`, `A$20.00`. An exponent
  /// past `displayExponentMax` is shown as raw units (`541e-40 USD`), never as a wrong amount.
  public var display: String {
    let prefix: String =
      switch currency {
      case "USD": "US$"
      case "AUD": "A$"
      case "CAD": "C$"
      case "NZD": "NZ$"
      case "EUR": "\u{20AC}"
      case "GBP": "\u{A3}"
      default: currency + " "
      }
    guard exponent <= Self.displayExponentMax, let scale = Self.scale(exponent) else {
      return "\(amountMinor)e-\(exponent) \(currency)"
    }
    let units = amountMinor.magnitude
    let sign = amountMinor < 0 ? "-" : ""
    if exponent == 0 { return "\(sign)\(prefix)\(units)" }
    let fraction = String(units % scale)
    let padded = String(repeating: "0", count: max(0, exponent - fraction.count)) + fraction
    return "\(sign)\(prefix)\(units / scale).\(padded)"
  }

  /// This less `other`, in the same currency and exponent; nil when they differ (a client never
  /// subtracts across units) or the subtraction overflows.
  public func minus(_ other: Money) -> Money? {
    guard currency == other.currency, exponent == other.exponent else { return nil }
    let (result, overflow) = amountMinor.subtractingReportingOverflow(other.amountMinor)
    return overflow ? nil : Money(amountMinor: result, currency: currency, exponent: exponent)
  }

  /// Whether the amount is under `units` whole units of its currency (`10` for ten dollars);
  /// nil when the exponent is too large to say.
  public func isUnder(wholeUnits units: Int) -> Bool? {
    guard exponent <= Self.displayExponentMax, let scale = Self.scale(exponent) else { return nil }
    let (limit, overflow) = Int(truncatingIfNeeded: scale).multipliedReportingOverflow(by: units)
    return overflow ? nil : amountMinor < limit
  }

  /// This amount's share of `whole` (0 to 1 and over), in the same unit; nil when the units
  /// differ or `whole` is not above zero.
  public func share(of whole: Money) -> Double? {
    guard currency == whole.currency, exponent == whole.exponent, whole.amountMinor > 0
    else { return nil }
    return Double(amountMinor) / Double(whole.amountMinor)
  }

  private static func scale(_ exponent: Int) -> UInt? {
    guard exponent >= 0, exponent <= displayExponentMax else { return nil }
    var scale: UInt = 1
    for _ in 0..<exponent { scale *= 10 }
    return scale
  }
}

/// The `usage-spend` event: the account's extra usage as the usage endpoint last gave it. Every
/// figure is optional, and absent means unknown, never zero: a chart shows "unknown" for one, and
/// never calls the cap a balance. Account-wide: a front end keeps the newest by `fetchedAt` per
/// `source` (`keeping(_:over:)`).
public struct UsageSpend: Equatable, Hashable, Sendable {
  /// `claude-subscription`, as for `usage-limits`.
  public var source: String
  /// When the figures were fetched, not when they were sent.
  public var fetchedAt: Date
  /// Extra usage is turned on for the account.
  public var enabled: Bool?
  /// Spent this month.
  public var used: Money?
  /// True when a monthly cap is set (`limit` is then there, unless it can't be read), false when
  /// the endpoint says there is none, nil when that is not known.
  public var capped: Bool?
  /// The monthly cap; only with `capped` true.
  public var limit: Money?
  /// The prepaid balance, only when the endpoint gives one: absent is unknown, never zero.
  public var balance: Money?
  /// The endpoint's own word (`normal`, ...), passed through.
  public var severity: String?
  /// The spend reached the cap.
  public var limitHit: Bool?
  /// The last fetch failed at this time; the figures are from `fetchedAt`.
  public var failedAt: Date?
  /// That failure's short words (`unauthorised`, `rate-limited`, `network`, `bad-response`).
  public var error: String?

  public init(
    source: String, fetchedAt: Date, enabled: Bool? = nil, used: Money? = nil,
    capped: Bool? = nil, limit: Money? = nil, balance: Money? = nil, severity: String? = nil,
    limitHit: Bool? = nil, failedAt: Date? = nil, error: String? = nil
  ) {
    self.source = source
    self.fetchedAt = fetchedAt
    self.enabled = enabled
    self.used = used
    self.capped = capped
    self.limit = limit
    self.balance = balance
    self.severity = severity
    self.limitHit = limitHit
    self.failedAt = failedAt
    self.error = error
  }

  /// The event in a decoded JSON object; nil without a `source` and a `fetched_at`. A figure of
  /// the wrong type, or a money that can't be read, is absent. It reads the cache file
  /// (`usage-spend.json`) as it is too, and ignores the keys it doesn't know.
  public init?(object: [String: Any]) {
    guard let source = object["source"] as? String, !source.isEmpty,
      let fetched = UsageSpendJSON.double(object["fetched_at"])
    else { return nil }
    self.init(
      source: source, fetchedAt: Date(timeIntervalSince1970: fetched),
      enabled: UsageSpendJSON.bool(object["enabled"]), used: Money(object: object["used"]),
      capped: UsageSpendJSON.bool(object["capped"]), limit: Money(object: object["limit"]),
      balance: Money(object: object["balance"]),
      severity: (object["severity"] as? String).flatMap { $0.isEmpty ? nil : $0 },
      limitHit: UsageSpendJSON.bool(object["limit_hit"]),
      failedAt: UsageSpendJSON.double(object["failed_at"]).map { Date(timeIntervalSince1970: $0) },
      error: (object["error"] as? String).flatMap { $0.isEmpty ? nil : $0 })
  }

  /// Whether these figures are at least as new as `other`'s (a tie goes to the later arrival, so
  /// the caller asks `new.supersedes(held)`).
  public func supersedes(_ other: UsageSpend) -> Bool { fetchedAt >= other.fetchedAt }

  /// The newest of a new set and the one held, per source: the new one when it supersedes.
  public static func keeping(_ new: UsageSpend, over held: UsageSpend?) -> UsageSpend {
    guard let held, held.source == new.source else { return new }
    return new.supersedes(held) ? new : held
  }

  /// A cap is set but can't be read (`capped` true with no `limit`): a chart says "capped,
  /// amount unknown", not an uncapped account.
  public var capUnreadable: Bool { capped == true && limit == nil }

  /// The spend has reached the cap: the endpoint says so, or `used` is at or over `limit` in one
  /// unit.
  public var capReached: Bool {
    if limitHit == true { return true }
    guard let used, let limit, used.currency == limit.currency, used.exponent == limit.exponent
    else { return false }
    return limit.amountMinor > 0 && used.amountMinor >= limit.amountMinor
  }
}

/// JSON values as `JSONSerialization` gives them: a boolean is not a number here.
enum UsageSpendJSON {
  static func isBoolean(_ number: NSNumber) -> Bool {
    #if canImport(Darwin)
      return CFGetTypeID(number) == CFBooleanGetTypeID()
    #else
      return String(cString: number.objCType) == "c"
    #endif
  }

  static func bool(_ value: Any?) -> Bool? {
    guard let number = value as? NSNumber, isBoolean(number) else { return nil }
    return number.boolValue
  }

  static func double(_ value: Any?) -> Double? {
    guard let number = value as? NSNumber, !isBoolean(number) else { return nil }
    return number.doubleValue
  }

  /// A whole number: a fraction (`5.41`) is not one.
  static func integer(_ value: Any?) -> Int? {
    guard let number = value as? NSNumber, !isBoolean(number) else { return nil }
    let double = number.doubleValue
    guard double == double.rounded(), abs(double) < 9.0e15 else { return nil }
    return Int(double)
  }
}
