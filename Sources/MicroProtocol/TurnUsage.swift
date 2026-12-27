import Foundation
import MacsSharedCore

/// A turn's token cost and speed, added up from its `usage` events (MICA sends one per
/// model request, and a turn with tool calls makes several). Every count is optional,
/// as on the wire: nil when no request in the turn reported it.
public struct TurnUsage: Equatable, Hashable, Sendable {
  public var requests = 0
  public var input: Int?
  public var cacheRead: Int?
  public var cacheCreated: Int?
  public var cached: Int?
  public var output: Int?
  /// The first request's time to first token: how long the turn waited before
  /// anything came back.
  public var firstTokenMS: Int?
  /// Output tokens and generation time (`latency_ms - ttft_ms`) over the requests that
  /// reported all three, for the rate: the time spent waiting for the first token
  /// isn't streaming time.
  public var streamedTokens = 0
  public var streamingMS = 0
  /// When the turn ended (its last entry's `at`, else when its end arrived): the
  /// line's last item, in `timeZone`. Nil until the turn ends.
  public var endedAt: Date?
  /// The zone the end is shown in: the Mac's own, with the offset in force then.
  public var timeZone: TimeZone = .current

  public init() {}

  /// This turn with one more request's usage in it.
  public func adding(_ usage: MicaUsage) -> TurnUsage {
    var sum = self
    sum.requests += 1
    sum.input = Self.add(input, usage.input)
    sum.cacheRead = Self.add(cacheRead, usage.cacheRead)
    sum.cacheCreated = Self.add(cacheCreated, usage.cacheCreated)
    sum.cached = Self.add(cached, usage.cached)
    sum.output = Self.add(output, usage.output)
    if requests == 0 { sum.firstTokenMS = usage.ttftMS }
    if let output = usage.output, let latency = usage.latencyMS, let ttft = usage.ttftMS,
      latency > ttft
    {
      sum.streamedTokens += output
      sum.streamingMS += latency - ttft
    }
    return sum
  }

  private static func add(_ a: Int?, _ b: Int?) -> Int? {
    switch (a, b) {
    case (nil, nil): nil
    default: (a ?? 0) + (b ?? 0)
    }
  }

  /// Output tokens per second while streaming; nil when no request timed its stream.
  public var tokensPerSecond: Double? {
    streamingMS > 0 ? Double(streamedTokens) * 1000 / Double(streamingMS) : nil
  }

  /// The line under a turn, from whatever is present:
  /// `3 requests · 12.3k in (40 cached) · 789 out · 42 tok/s · first token 0.4 s ·
  /// 2026-11-09 17:15:42+11:00` (this order since 8 Nov, the user: requests, in, out,
  /// rate, first token; the end's date-time last since 9 Nov).
  public var summary: String {
    var parts: [String] = []
    if requests > 1 { parts.append("\(requests) requests") }
    if let input {
      var cache: [String] = []
      if let hits = cacheRead ?? cached, hits > 0 { cache.append("\(Self.count(hits)) cached") }
      if let writes = cacheCreated, writes > 0 { cache.append("\(Self.count(writes)) written") }
      parts.append(
        "\(Self.count(input)) in" + (cache.isEmpty ? "" : " (\(cache.joined(separator: ", ")))"))
    }
    if let output { parts.append("\(Self.count(output)) out") }
    if let rate = tokensPerSecond { parts.append(String(format: "%.0f tok/s", rate)) }
    if let firstTokenMS {
      parts.append(String(format: "first token %.1f s", Double(firstTokenMS) / 1000))
    }
    if let endedAt { parts.append(Self.stamp(endedAt, in: timeZone)) }
    return parts.joined(separator: " · ")
  }

  /// A date-time as the line shows it: ISO 8601 with a space for the `T`, to the
  /// second, with the offset in force then in `timeZone` (`+11:00`, never `Z`):
  /// `2026-11-09 17:15:42+11:00`.
  public static func stamp(_ date: Date, in timeZone: TimeZone = .current) -> String {
    DateTextCache.string(date, pattern: "yyyy-MM-dd HH:mm:ssxxx", in: timeZone)
  }

  /// A row's date-time as a menu's first line shows it: `stamp` and the weekday, in English
  /// whatever the device's language: `2026-11-29 09:24:14+08:00 (Sun)`.
  public static func menuStamp(_ date: Date, in timeZone: TimeZone = .current) -> String {
    DateTextCache.string(date, pattern: "yyyy-MM-dd HH:mm:ssxxx '('EEE')'", in: timeZone)
  }

  /// A transcript row's context menu title, shared by FXMacroscope and FXIsoscope: the row's
  /// `menuStamp`, and under it the row's `hover` text (a turn's last row: its usage line) when
  /// that says more than the time; nil for a row with neither. A usage line ends in the turn's
  /// end time: when that is the row's own second (a turn's last row) it is dropped from the
  /// hover, so the menu shows the time once.
  public static func menuTitle(
    at date: Date?, hover: String?, in timeZone: TimeZone = .current
  ) -> String? {
    let time = date.map { menuStamp($0, in: timeZone) }
    guard let hover, !hover.isEmpty else { return time }
    let rest = dropping(endOf: hover, whenAt: date)
    guard !rest.isEmpty else { return time }
    return [time, rest].compactMap { $0 }.joined(separator: "\n")
  }

  /// `text` without the date-time that ends it, the line's last ` · ` part or all of it, when
  /// that is a `stamp` of the same second as `date`; `text` as it was otherwise.
  private static func dropping(endOf text: String, whenAt date: Date?) -> String {
    let length = "2026-11-09 17:15:42+11:00".count
    guard let date, text.count >= length else { return text }
    let tail = String(text.suffix(length))
    var iso = tail
    guard iso.count == length else { return text }
    iso.replaceSubrange(
      iso.index(iso.startIndex, offsetBy: 10)...iso.index(iso.startIndex, offsetBy: 10), with: "T")
    guard let end = Self.date(fromRecordTime: iso),
      Int(end.timeIntervalSince1970.rounded(.down)) == Int(date.timeIntervalSince1970.rounded(.down))
    else { return text }
    let head = String(text.dropLast(length))
    if head.isEmpty { return "" }
    return head.hasSuffix(" · ") ? String(head.dropLast(3)) : text
  }

  /// A record entry's `at` (RFC 3339, with its offset) as a date; nil if it isn't one.
  public static func date(fromRecordTime at: String) -> Date? {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    if let date = formatter.date(from: at) { return date }
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.date(from: at)
  }

  /// A token count, short: `789`, `1.0k` to `9.9k`, then whole thousands (`10k`, `123k`),
  /// then `1.0M`. The unit is chosen by the rounded value, so 9,960 is `10k` (never
  /// `10.0k`) and 999,600 is `1.0M` (never `1000k`). Integer arithmetic, so a count on a
  /// rounding edge never depends on floating point.
  static func count(_ n: Int) -> String {
    switch n {
    case ..<1_000:
      return "\(n)"
    case ..<9_950:
      let tenths = (n + 50) / 100  // tenths of a thousand, rounded half up
      return "\(tenths / 10).\(tenths % 10)k"
    case ..<999_500:
      return "\((n + 500) / 1_000)k"
    default:
      return String(format: "%.1fM", Double(n) / 1_000_000)
    }
  }
}
