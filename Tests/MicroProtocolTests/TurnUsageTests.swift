import Foundation
import MicroProtocol
import Testing

/// A turn's usage line: what it adds up, and how it reads from whatever is present.
struct TurnUsageTests {
  private func turn(_ usages: MicaUsage...) -> TurnUsage {
    usages.reduce(TurnUsage()) { $0.adding($1) }
  }

  @Test func theFullLineReadsInOrder() {
    let usage = turn(
      MicaUsage(input: 12_345, cacheRead: 40, cacheCreated: 12, output: 789, latencyMS: 2_468, ttftMS: 412))
    #expect(usage.summary == "12k in (40 cached, 12 written) · 789 out · 384 tok/s · first token 0.4 s")
  }

  @Test func openAIStyleCachedCountsAsCached() {
    #expect(turn(MicaUsage(input: 100, cached: 56)).summary == "100 in (56 cached)")
  }

  @Test func onlyWhatIsPresentIsShown() {
    #expect(turn(MicaUsage(output: 5)).summary == "5 out")
    #expect(turn(MicaUsage(input: 2_000_000)).summary == "2.0M in")
    #expect(turn(MicaUsage(input: 100, cacheRead: 0)).summary == "100 in", "no zero cache")
    #expect(turn(MicaUsage()).summary == "")
  }

  @Test func theMenuStampAddsTheWeekday() {
    let melbourne = TimeZone(identifier: "Australia/Melbourne")!
    let perth = TimeZone(identifier: "Australia/Perth")!
    let date = Date(timeIntervalSince1970: 1_796_072_400)
    #expect(TurnUsage.menuStamp(date, in: melbourne) == "2026-12-01 08:00:00+11:00 (Tue)")
    #expect(TurnUsage.menuStamp(date, in: perth) == "2026-12-01 05:00:00+08:00 (Tue)")
    let sunday = Date(timeIntervalSince1970: 1_795_915_454)
    #expect(TurnUsage.menuStamp(sunday, in: perth) == "2026-11-29 09:24:14+08:00 (Sun)")
  }

  @Test func theMenuTitleIsTheStampAndTheHoverUnderIt() {
    let melbourne = TimeZone(identifier: "Australia/Melbourne")!
    let date = Date(timeIntervalSince1970: 1_796_072_400)
    let stamp = "2026-12-01 08:00:00+11:00 (Tue)"
    #expect(TurnUsage.menuTitle(at: date, hover: nil, in: melbourne) == stamp)
    #expect(TurnUsage.menuTitle(at: date, hover: "", in: melbourne) == stamp)
    #expect(
      TurnUsage.menuTitle(at: date, hover: "12k in · 789 out", in: melbourne)
        == stamp + "\n12k in · 789 out")
    #expect(
      TurnUsage.menuTitle(at: date, hover: TurnUsage.stamp(date, in: melbourne), in: melbourne)
        == stamp, "a hover that is only the time adds nothing")
    let end = TurnUsage.stamp(date, in: melbourne)
    #expect(
      TurnUsage.menuTitle(at: date, hover: "12k in · 789 out · " + end, in: melbourne)
        == stamp + "\n12k in · 789 out", "the usage line's end time is the stamp again: dropped")
    #expect(
      TurnUsage.menuTitle(
        at: date.addingTimeInterval(0.4), hover: "789 out · " + end, in: melbourne)
        == "2026-12-01 08:00:00+11:00 (Tue)\n789 out", "the same second, to a fraction")
    let later = TurnUsage.stamp(date.addingTimeInterval(5), in: melbourne)
    #expect(
      TurnUsage.menuTitle(at: date, hover: "789 out · " + later, in: melbourne)
        == stamp + "\n789 out · " + later, "another second stays")
    #expect(
      TurnUsage.menuTitle(
        at: date, hover: "789 out · " + TurnUsage.stamp(date, in: TimeZone(identifier: "UTC")!),
        in: melbourne) == stamp + "\n789 out", "the same instant in another zone is dropped")
    #expect(TurnUsage.menuTitle(at: nil, hover: "5 out · " + end, in: melbourne) == "5 out · " + end)
    #expect(TurnUsage.menuTitle(at: nil, hover: "5 out", in: melbourne) == "5 out")
    #expect(TurnUsage.menuTitle(at: nil, hover: nil, in: melbourne) == nil)
  }

  @Test func theRateCountsOnlyTimedStreams() {
    // The second request has no timing, and the third never streamed (latency = ttft):
    // neither joins the rate, though both count as output.
    let usage = turn(
      MicaUsage(output: 100, latencyMS: 1_500, ttftMS: 500),
      MicaUsage(output: 900),
      MicaUsage(output: 50, latencyMS: 300, ttftMS: 300))
    #expect(usage.output == 1_050)
    #expect(usage.tokensPerSecond == 100)
    #expect(usage.requests == 3)
  }

  @Test func noTimingMeansNoRate() {
    #expect(turn(MicaUsage(output: 10)).tokensPerSecond == nil)
  }

  /// 2026-11-09 06:15:42 UTC: 17:15:42 in Melbourne's summer.
  private let end = Date(timeIntervalSince1970: 1_762_668_942)
  private let melbourne = TimeZone(identifier: "Australia/Melbourne")!

  @Test func theEndIsLastAsALocalDateTimeWithItsOffset() {
    var usage = turn(
      MicaUsage(
        input: 12_345, cacheRead: 40, cacheCreated: 12, output: 789, latencyMS: 2_468,
        ttftMS: 412),
      MicaUsage(input: 0, output: 0))
    usage.endedAt = end
    usage.timeZone = melbourne
    #expect(
      usage.summary
        == "2 requests · 12k in (40 cached, 12 written) · 789 out · 384 tok/s · first token 0.4 s"
        + " · 2025-11-09 17:15:42+11:00")
  }

  @Test func theEndAloneOrWithAnyItemReadsTheSame() {
    var bare = TurnUsage()
    bare.endedAt = end
    bare.timeZone = melbourne
    #expect(bare.summary == "2025-11-09 17:15:42+11:00")
    var out = turn(MicaUsage(output: 5))
    out.endedAt = end
    out.timeZone = melbourne
    #expect(out.summary == "5 out · 2025-11-09 17:15:42+11:00")
    #expect(turn(MicaUsage(output: 5)).summary == "5 out", "no end, no stamp")
  }

  @Test func theStampHasSecondsASpaceAndTheOffsetInForceThen() {
    #expect(TurnUsage.stamp(end, in: melbourne) == "2025-11-09 17:15:42+11:00")
    let winter = Date(timeIntervalSince1970: 1_750_000_000)  // 2025-06-15, AEST
    #expect(TurnUsage.stamp(winter, in: melbourne).hasSuffix("+10:00"))
    let utc = TimeZone(identifier: "UTC")!
    #expect(TurnUsage.stamp(end, in: utc) == "2025-11-09 06:15:42+00:00", "never Z")
    let india = TimeZone(secondsFromGMT: 19_800)!
    #expect(TurnUsage.stamp(end, in: india) == "2025-11-09 11:45:42+05:30")
  }

  @Test func aRecordTimeIsReadWithItsOffset() {
    #expect(TurnUsage.date(fromRecordTime: "2025-11-09T17:15:42+11:00") == end)
    #expect(TurnUsage.date(fromRecordTime: "2025-11-09T06:15:42Z") == end)
    #expect(TurnUsage.date(fromRecordTime: "not a time") == nil)
  }

  @Test func theFirstTokenIsTheFirstRequests() {
    let usage = turn(
      MicaUsage(output: 1, latencyMS: 3_000, ttftMS: 2_000),
      MicaUsage(output: 1, latencyMS: 600, ttftMS: 100))
    #expect(usage.firstTokenMS == 2_000)
  }
}
