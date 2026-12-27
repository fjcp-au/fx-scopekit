import Foundation
import MacsSharedCore
import Testing

struct CacheCountdownTests {
  let now = Date(timeIntervalSince1970: 1_000_000)

  private func countdown(_ secondsLeft: Double) -> CacheCountdown? {
    CacheCountdown(expiresAt: now.addingTimeInterval(secondsLeft), now: now)
  }

  @Test func noExpiryShowsNothing() {
    #expect(CacheCountdown(expiresAt: nil, now: now) == nil)
  }

  @Test(arguments: [
    (600.0, "cache 10:00"), (252, "cache 4:12"), (60, "cache 1:00"), (61, "cache 1:01"),
    (9.2, "cache 0:10"), (0.4, "cache 0:01"),
  ])
  func tenMinutesOrLessIsMinutesAndSeconds(left: Double, text: String) {
    #expect(countdown(left)?.text == text)
  }

  @Test(arguments: [
    (600.5, "cache 10m"), (3_120, "cache 52m"), (3_599.5, "cache 59m"), (3_600, "cache 1h 0m"),
    (5_430, "cache 1h 30m"), (7_200, "cache 2h 0m"),
  ])
  func aboveTenMinutesIsMinutesThenHours(left: Double, text: String) {
    #expect(countdown(left)?.text == text)
  }

  @Test func underAMinuteIsAmber() {
    #expect(countdown(61)?.tone == .plain)
    #expect(countdown(60)?.tone == .plain, "it reads 1:00")
    #expect(countdown(59)?.tone == .expiring)
    #expect(countdown(0.4)?.tone == .expiring)
    #expect(countdown(3_120)?.tone == .plain)
  }

  @Test(arguments: [0.0, -1, -3_600])
  func pastIsColdAndDimmed(left: Double) {
    #expect(countdown(left) == CacheCountdown(text: "cache cold", tone: .cold))
  }

  // MARK: When it redraws

  /// Every tick from `start` to the end of the walk, the start first.
  private func ticks(from start: Date, expiresAt: Date) -> [Date] {
    var all = [start]
    while let next = CacheCountdown.nextTick(expiresAt: expiresAt, after: all.last!) {
      all.append(next)
      if all.count > 100_000 { break }
    }
    return all
  }

  private func text(at moment: Date, expiresAt: Date) -> String? {
    CacheCountdown(expiresAt: expiresAt, now: moment)?.text
  }

  @Test func theTicksStopAtTheExpiry() {
    let expiry = now.addingTimeInterval(300)
    let all = ticks(from: now, expiresAt: expiry)
    #expect(all.count < 100_000, "the walk ends")
    #expect(all.last == expiry.addingTimeInterval(CacheCountdown.tickLead), "at the expiry")
    #expect(text(at: all.last!, expiresAt: expiry) == "cache cold")
    #expect(CacheCountdown.nextTick(expiresAt: expiry, after: all.last!) == nil)
    #expect(CacheCountdown.nextTick(expiresAt: expiry, after: expiry.addingTimeInterval(5)) == nil)
    #expect(CacheCountdown.nextTick(expiresAt: expiry, after: expiry.addingTimeInterval(-1000)) != nil)
  }

  @Test func theTicksAreIncreasingAndEachChangesTheText() {
    let expiry = now.addingTimeInterval(4_000)
    let all = ticks(from: now, expiresAt: expiry)
    for (earlier, later) in zip(all, all.dropFirst()) { #expect(later > earlier) }
    // Past the start (which may fall anywhere), no tick redraws the text it had.
    let shown = all.dropFirst().map { text(at: $0, expiresAt: expiry) }
    for (earlier, later) in zip(shown, shown.dropFirst()) { #expect(earlier != later) }
  }

  @Test func theTextAtAnyMomentIsTheLastTicksText() {
    let expiry = now.addingTimeInterval(1_500.5)
    let all = ticks(from: now, expiresAt: expiry)
    // Sampled between the changes (a quarter and three quarters of a second in), which
    // fall on whole seconds; the text shows up to `tickLead` late, never wrong for longer.
    var step = 0
    while step < 3_020 {
      let moment = now.addingTimeInterval(Double(step) * 0.5 + 0.25)
      let drawn = all.last { $0 <= moment }
      #expect(drawn.map { text(at: $0, expiresAt: expiry) } == text(at: moment, expiresAt: expiry))
      step += 1
    }
  }

  @Test func farFromTheExpiryItTicksOnlyEachMinute() {
    let expiry = now.addingTimeInterval(7_200)
    let all = ticks(from: now, expiresAt: expiry)
    let early = all.filter { $0 < expiry.addingTimeInterval(-601) }
    #expect(early.count <= 120, "a minute apart, not a second")
    #expect(all.count < 7_200 / 2)
  }

  @Test func theLastTenMinutesTickEachSecond() {
    let expiry = now.addingTimeInterval(120)
    let all = ticks(from: now, expiresAt: expiry)
    #expect(all.count > 118)
  }
}
