import Foundation
import Testing

@testable import MacsSharedCore

/// The row's words for a usage limit (fx-microprotocol 6.6.0, `docs/limits.md`).
struct LimitStatusTests {
  private let perth = TimeZone(identifier: "Australia/Perth")!
  private let melbourne = TimeZone(identifier: "Australia/Melbourne")!
  /// 2026-11-26 18:20 in Perth (10:20 UTC): the fixture's `resets_at`.
  private let reset = Date(timeIntervalSince1970: 1_795_688_400)
  /// The same day, 14:10 in Perth.
  private let now = Date(timeIntervalSince1970: 1_795_673_400)

  @Test func theKindsReadAsTheWireNamesThem() {
    #expect(LimitKind(wire: "window") == .window)
    #expect(LimitKind(wire: "credit") == .credit)
    #expect(LimitKind(wire: "cap") == .cap)
    #expect(LimitKind(wire: "rate") == .other, "a kind this build doesn't know")
    #expect(LimitKind(wire: nil) == .other, "an absent one too")
  }

  @Test func aWindowSaysWhenItLiftsInTheZone() {
    let status = LimitStatus(kind: .window, resetsAt: reset, topup: true)
    #expect(status.words(now: now, timeZone: perth) == "Limited · until 18:20")
    #expect(status.words(now: now, timeZone: melbourne) == "Limited · until 21:20")
  }

  @Test func aResetOnAnotherDayNamesTheDay() {
    let status = LimitStatus(kind: .window, resetsAt: reset)
    let tomorrow = now.addingTimeInterval(86_400)
    let words = status.words(now: tomorrow, timeZone: perth)
    #expect(words == "Limited · until Thu 26 Nov 18:20")
    // in Melbourne the same instant is 21:20, still the 26th
    #expect(status.words(now: now, timeZone: melbourne) == "Limited · until 21:20")
  }

  @Test func creditAndACapWithNoResetSaySoInWords() {
    #expect(LimitStatus(kind: .credit).words(timeZone: perth) == "Limited · out of credit")
    #expect(LimitStatus(kind: .cap).words(timeZone: perth) == "Limited · at its spending cap")
    #expect(LimitStatus(kind: .window).words(timeZone: perth) == "Limited")
    #expect(LimitStatus(kind: .other).words(timeZone: perth) == "Limited")
  }

  @Test func aResetWinsOverTheKindsWords() {
    #expect(
      LimitStatus(kind: .cap, resetsAt: reset).words(now: now, timeZone: perth)
        == "Limited · until 18:20")
  }

  @Test func oneSymbolForEveryKind() {
    #expect(LimitStatus.symbol == "hourglass")
  }
}
