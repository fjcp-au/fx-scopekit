import Foundation

/// How a time zone is named beside a time, so a reader can tell whose local time it is.

/// A zone's city: the last part of its identifier, underscores as spaces
/// (`America/New_York` → `New York`); an identifier with no `/` (`UTC`, `GMT`) as it is.
public func zoneCity(_ timeZone: TimeZone) -> String {
  let identifier = timeZone.identifier
  guard identifier.contains("/"), let city = identifier.split(separator: "/").last else {
    return identifier
  }
  return city.replacingOccurrences(of: "_", with: " ")
}

/// A zone's short tag: the first three letters of its city in capitals
/// (`America/New_York` → `NEW`); an identifier with no `/` as it is.
public func zoneTag(_ timeZone: TimeZone) -> String {
  let identifier = timeZone.identifier
  guard identifier.contains("/"), let city = identifier.split(separator: "/").last else {
    return identifier
  }
  return String(city.prefix(3)).uppercased()
}
