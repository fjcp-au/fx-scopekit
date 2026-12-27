import Foundation
import MicroProtocol
import Testing

/// The `usage-limits` event (fx-microprotocol 1.79.0): decoding, the newest figures
/// across sessions, what a transcript keeps, and the gauge's lines.
@MainActor
struct UsageLimitsTests {
  private static func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

  /// The spec's example: observed Wed 11 Nov 2026 8:40 pm in Melbourne; the five-hour
  /// window resets Thu 12:10 am, the seven-day Fri 13 Nov 1:00 pm.
  private static let example =
    #"{"type":"usage-limits","source":"claude-subscription","observed_at":1794390000,"status":"allowed","resets_at":1794402600,"limiting_window":"five_hour","windows":[{"name":"five_hour","utilization":0.24,"resets_at":1794402600,"status":"allowed"},{"name":"seven_day","utilization":0.17,"resets_at":1794535200,"status":"allowed"}],"overage":{"status":"allowed","in_use":false,"resets_at":1796083200}}"#

  private func limits(_ line: String = example) throws -> MicaUsageLimits {
    guard case .usageLimits(let limits)? = MicaMessage(line: line) else {
      Issue.record("not decoded: \(line)")
      throw CancellationError()
    }
    return limits
  }

  @Test func theEventDecodes() throws {
    let l = try limits()
    #expect(l.source == MicaUsageLimits.claudeSubscription)
    #expect(l.observedAt == Self.at(1_794_390_000))
    #expect(l.limitingWindow == "five_hour")
    #expect(l.windows.map(\.name) == ["five_hour", "seven_day"])
    #expect(l.windows.first?.utilization == 0.24)
    #expect(l.overage == .init(status: "allowed", inUse: false, resetsAt: Self.at(1_796_083_200)))
  }

  @Test func onlySourceAndObservedAtAreRequired() throws {
    let bare = try limits(#"{"type":"usage-limits","source":"other","observed_at":5}"#)
    #expect(bare == MicaUsageLimits(source: "other", observedAt: Self.at(5)))
    #expect(MicaMessage(line: #"{"type":"usage-limits","observed_at":5}"#) == .unknown(type: "usage-limits"))
    #expect(MicaMessage(line: #"{"type":"usage-limits","source":"x"}"#) == .unknown(type: "usage-limits"))
    let odd = try limits(
      #"{"type":"usage-limits","source":"x","observed_at":5,"status":7,"windows":[{"utilization":0.5},{"name":"w","utilization":"lots","resets_at":true}],"overage":{"in_use":1}}"#
    )
    #expect(odd.status == nil, "a field of the wrong type is absent")
    #expect(odd.windows == [.init(name: "w")], "a window without a name is skipped")
    #expect(odd.overage == .init(), "in_use must be a boolean")
  }

  @Test func theNewestOfEachSourceIsShown() {
    let older = MicaUsageLimits(source: "a", observedAt: Self.at(10), status: "old")
    let newer = MicaUsageLimits(source: "a", observedAt: Self.at(20), status: "new")
    let other = MicaUsageLimits(source: "b", observedAt: Self.at(1))
    #expect(MicaUsageLimits.newest([older, other, newer]) == [newer, other])
    #expect(MicaUsageLimits.newest([newer, older]) == [newer])
    #expect(MicaUsageLimits.keeping(older, over: newer) == newer, "an older report never wins")
    #expect(MicaUsageLimits.keeping(newer, over: older) == newer)
    #expect(MicaUsageLimits.keeping(older, over: nil) == older)
  }

  @Test func aTranscriptKeepsItsSessionsNewest() throws {
    let t = MicaTranscript()
    t.started()
    #expect(t.usageLimits == nil)
    let l = try limits()
    t.apply(.message(.usageLimits(l)))
    #expect(t.usageLimits == l)
    var stale = l
    stale.observedAt = Self.at(1)
    t.apply(.message(.usageLimits(stale)))
    #expect(t.usageLimits == l, "a late, older report is ignored")
    #expect(t.entries.isEmpty, "state, not conversation: nothing is drawn")
  }

  @Test func theGaugeReadsEachWindowInTheGaugesZone() throws {
    // Thu 12 Nov 2026, 12:05 am in Melbourne.
    let melbourne = TimeZone(identifier: "Australia/Melbourne")!
    let gauge = UsageGauge(try limits(), now: Self.at(1_794_402_300), timeZone: melbourne)
    #expect(
      gauge.lines.map(\.full)
        == ["5-hour 24% · Resets 00:10 MEL", "Weekly 17% · Resets Fri 13:00 MEL"])
    #expect(gauge.lines.map(\.isLimiting) == [true, false])
    #expect(gauge.lines.map(\.resetTime) == ["00:10 MEL", "Fri 13:00 MEL"])
    #expect(gauge.lines.map(\.resetPassedTime) == [nil, nil])
    #expect(gauge.level == .normal)
    #expect(gauge.overage == nil, "overage only while in use")
  }

  @Test func aWindowNearingOrAtItsCapIsMarked() {
    let now = Self.at(0)
    func gauge(_ status: String?, _ share: Double?) -> UsageGauge {
      UsageGauge(
        MicaUsageLimits(
          source: "x", observedAt: now,
          windows: [.init(name: "five_hour", utilization: share, resetsAt: Self.at(60), status: status)]),
        now: now)
    }
    #expect(gauge("allowed", 0.79).level == .normal)
    #expect(gauge("allowed", 0.8).level == .warning)
    #expect(gauge("allowed_warning", 0.1).level == .warning)
    #expect(gauge("rejected", 0.1).level == .error)
    #expect(gauge("something-new", nil).level == .normal, "an unknown status is shown, not feared")
    #expect(
      UsageGauge(MicaUsageLimits(source: "x", observedAt: now, status: "rejected"), now: now).level
        == .error, "the overall status counts too")
  }

  @Test func aWindowPastItsResetSaysSo() {
    let melbourne = TimeZone(identifier: "Australia/Melbourne")!
    let gauge = UsageGauge(
      MicaUsageLimits(
        source: "x", observedAt: Self.at(1_794_390_000),
        windows: [
          .init(name: "five_hour", utilization: 0.95, resetsAt: Self.at(1_794_402_600), status: "allowed")
        ]),
      now: Self.at(1_794_403_000), timeZone: melbourne)
    #expect(gauge.lines.map(\.full) == ["5-hour · Reset since 00:10 MEL"])
    #expect(gauge.lines.map(\.resetTime) == [nil], "no time to wait for")
    #expect(gauge.lines.map(\.resetPassedTime) == ["00:10 MEL"], "apps never read the text")
    #expect(gauge.level == .normal, "the figures predate the reset")
  }

  @Test func withoutWindowsTheTopLevelFiguresStand() throws {
    let l = try limits(
      #"{"type":"usage-limits","source":"claude-subscription","observed_at":1794390000,"status":"allowed_warning","resets_at":1794402600,"limiting_window":"five_hour"}"#
    )
    let gauge = UsageGauge(
      l, now: Self.at(1_794_390_000), timeZone: TimeZone(identifier: "Australia/Melbourne")!)
    #expect(gauge.lines.map(\.full) == ["5-hour · Resets Thu 00:10 MEL"])
    #expect(gauge.level == .warning)
  }

  @Test func overageInUseIsShownAndFarResetsCarryTheDate() {
    let now = Self.at(1_794_390_000)
    let melbourne = TimeZone(identifier: "Australia/Melbourne")!
    let gauge = UsageGauge(
      MicaUsageLimits(
        source: "x", observedAt: now,
        windows: [.init(name: "seven_day_opus", utilization: 0.5, resetsAt: Self.at(1_796_083_200))],
        overage: .init(inUse: true)),
      now: now, timeZone: melbourne)
    #expect(gauge.overage == "Overage in use")
    #expect(gauge.lines.map(\.full) == ["Weekly Opus 50% · Resets Tue 1 Dec 11:00 MEL"])
    #expect(UsageGauge.label("some_new_window") == "Some new window")
    #expect(
      UsageGauge.label("claude-code_opus") == "claude-code opus",
      "an identifier first word keeps its case")
  }

  // MARK: times and their zone tag

  /// 1_794_390_000 is Wed 11 Nov 2026, 8:40 pm in Melbourne.
  private static let melbourne = TimeZone(identifier: "Australia/Melbourne")!

  @Test func aTimeIs24HourWithTheZonesTag() {
    let now = Self.at(1_794_390_000)
    // Same day as `now`: the time alone.
    #expect(
      UsageGauge.time(now, now: now, timeZone: Self.melbourne) == "20:40 MEL")
    // Past midnight, within the week: the weekday too.
    #expect(
      UsageGauge.time(Self.at(1_794_402_600), now: now, timeZone: Self.melbourne) == "Thu 00:10 MEL")
    // Later that day, still the same day.
    let thursday = Self.at(1_794_402_600 + 22 * 3600 + 50 * 60)
    #expect(UsageGauge.time(thursday, now: now, timeZone: Self.melbourne) == "Thu 23:00 MEL")
    // A week or more away: the date too.
    #expect(
      UsageGauge.time(Self.at(1_796_083_200), now: now, timeZone: Self.melbourne)
        == "Tue 1 Dec 11:00 MEL")
  }

  @Test func aTimeFollowsTheZoneItIsGiven() {
    let now = Self.at(1_794_390_000)
    let newYork = TimeZone(identifier: "America/New_York")!
    // 8:40 pm Wednesday Melbourne is 4:40 am Wednesday in New York (EST, -5).
    #expect(UsageGauge.time(now, now: now, timeZone: newYork) == "04:40 NEW")
    // A zone whose identifier names no city goes by its abbreviation.
    #expect(UsageGauge.time(now, now: now, timeZone: TimeZone(identifier: "GMT")!) == "09:40 GMT",
      "TimeZone(secondsFromGMT: 0) is also GMT, so the identifier names no city: its abbreviation stands")
  }

  @Test func aZoneTagIsTheCitysFirstThreeLettersInCapitals() {
    #expect(UsageGauge.zoneTag(Self.melbourne) == "MEL")
    #expect(UsageGauge.zoneTag(TimeZone(identifier: "America/New_York")!) == "NEW")
    #expect(UsageGauge.zoneTag(TimeZone(identifier: "Europe/London")!) == "LON")
    #expect(UsageGauge.zoneTag(TimeZone(identifier: "Africa/Dar_es_Salaam")!) == "DAR",
      "a city with underscores still reads its first three letters")
    #expect(UsageGauge.zoneTag(TimeZone(identifier: "GMT")!) == "GMT", "no city: the abbreviation")
    #expect(UsageGauge.zoneTag(TimeZone(secondsFromGMT: 0)!) == "GMT", "an unnamed zone is GMT")
  }

  @Test func resetsSaysWhatHappened() {
    let now = Self.at(1_794_390_000)
    #expect(
      UsageGauge.resets(Self.at(1_794_402_600), now: now, timeZone: Self.melbourne)
        == "Resets Thu 00:10 MEL")
    #expect(
      UsageGauge.resets(Self.at(1_794_390_000 - 60), now: now, timeZone: Self.melbourne)
        == "Reset since 20:39 MEL")
  }

  // MARK: time gone

  @Test func aWindowsLengthComesFromItsName() {
    #expect(MicaUsageLimits.Window(name: "five_hour").length == 18_000.0)
    #expect(MicaUsageLimits.Window(name: "seven_day").length == 604_800.0)
    #expect(MicaUsageLimits.Window(name: "seven_day_opus").length == 604_800.0)
    #expect(MicaUsageLimits.Window(name: "monthly").length == nil)
  }

  @Test func timeGoneIsTheShareOfTheWindowBeforeItsReset() {
    let now = Self.at(1_000_000)
    func gone(_ name: String, _ resets: TimeInterval?) -> Double? {
      MicaUsageLimits.Window(name: name, resetsAt: resets.map(Self.at)).timeGone(now: now)
    }
    #expect(gone("five_hour", 1_000_000 + 3 * 3600) == 0.4)
    #expect(gone("seven_day", 1_000_000 + 7 * 86400 / 2) == 0.5)
    #expect(gone("five_hour", 1_000_000 + 9 * 3600) == 0, "clamped")
    #expect(gone("five_hour", 1_000_000 - 1) == nil, "reset has passed")
    #expect(gone("five_hour", 1_000_000) == nil)
    #expect(gone("five_hour", nil) == nil)
    #expect(gone("other", 1_000_100) == nil, "unknown length")
  }

  @Test func aGaugeLineCarriesTheTimeGone() {
    let now = Self.at(1_000_000)
    let limits = MicaUsageLimits(
      source: "s", observedAt: now,
      windows: [
        .init(name: "five_hour", utilization: 0.2, resetsAt: Self.at(1_000_000 + 3 * 3600)),
        .init(name: "x", utilization: 0.2, resetsAt: Self.at(1_000_000 + 3600)),
      ])
    #expect(UsageGauge(limits, now: now).lines.map(\.timeGone) == [0.4, nil])
  }
}
