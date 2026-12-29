import Foundation
import Testing

@testable import MacsSharedCore

/// The extra-usage spend (fx-microprotocol 6.9.0, `docs/usage-limits.md`; arch's
/// `docs/2026-11-27-credit-balance-design.md`): the money, the event's figures, and the usage
/// gauge's third row.

private func money(_ amount: Int, _ currency: String = "USD", _ exponent: Int = 2) -> Money {
  Money(amountMinor: amount, currency: currency, exponent: exponent)
}

private let fetched = Date(timeIntervalSince1970: 1_794_390_000)  // 09:40 UTC
private let utc = TimeZone(identifier: "Atlantic/Reykjavik")!

private func spend(
  enabled: Bool? = true, used: Money? = money(541), capped: Bool? = true,
  limit: Money? = money(2000), balance: Money? = nil, severity: String? = "normal",
  limitHit: Bool? = nil, failedAt: Date? = nil, error: String? = nil
) -> UsageSpend {
  UsageSpend(
    source: "claude-subscription", fetchedAt: fetched, enabled: enabled, used: used,
    capped: capped, limit: limit, balance: balance, severity: severity, limitHit: limitHit,
    failedAt: failedAt, error: error)
}

private func row(_ spend: UsageSpend?, after seconds: TimeInterval = 60) -> ExtraUsageRow {
  ExtraUsageRow.make(spend: spend, now: fetched.addingTimeInterval(seconds), timeZone: utc)
}

@Suite struct MoneyTests {
  @Test func displaysWithTheCurrencysSymbolAndItsExponent() {
    #expect(money(541).display == "US$5.41")
    #expect(money(5).display == "US$0.05")
    #expect(money(0).display == "US$0.00")
    #expect(money(-5).display == "-US$0.05")
    #expect(money(2000, "AUD").display == "A$20.00")
    #expect(money(100, "CAD").display == "C$1.00")
    #expect(money(100, "NZD").display == "NZ$1.00")
    #expect(money(100, "EUR").display == "\u{20AC}1.00")
    #expect(money(100, "GBP").display == "\u{A3}1.00")
    #expect(money(250, "CHF").display == "CHF 2.50")
    #expect(money(500, "JPY", 0).display == "JPY 500")
    #expect(money(1234, "KWD", 3).display == "KWD 1.234")
  }

  @Test func anExponentPastTheLimitIsShownAsRawUnits() {
    #expect(money(541, "USD", 18).display == "US$0.000000000000000541")
    #expect(money(541, "USD", 19).display == "541e-19 USD")
    #expect(money(541, "USD", 40).display == "541e-40 USD")
  }

  @Test func readsAMoneyFromJSONAndGuardsWhatItIsGiven() throws {
    func read(_ text: String) throws -> Money? {
      Money(object: try JSONSerialization.jsonObject(with: Data(text.utf8)))
    }
    #expect(
      try read("{\"amount_minor\":541,\"currency\":\"USD\",\"exponent\":2}") == money(541))
    #expect(try read("{\"amount_minor\":5.41,\"currency\":\"USD\",\"exponent\":0}") == nil)
    #expect(try read("{\"amount_minor\":\"541\",\"currency\":\"USD\",\"exponent\":2}") == nil)
    #expect(try read("{\"amount_minor\":true,\"currency\":\"USD\",\"exponent\":2}") == nil)
    #expect(try read("{\"amount_minor\":1,\"currency\":\"\",\"exponent\":2}") == nil)
    #expect(try read("{\"amount_minor\":1,\"currency\":\"USD\",\"exponent\":-1}") == nil)
    #expect(try read("{\"amount_minor\":1,\"currency\":\"USD\"}") == nil)
    #expect(try read("{\"amount_minor\":541.0,\"currency\":\"USD\",\"exponent\":2}") == money(541))
    #expect(try read("[1]") == nil && Money(object: nil) == nil)
  }

  @Test func subtractsOnlyInOneUnit() {
    #expect(money(2000).minus(money(541)) == money(1459))
    #expect(money(2000).minus(money(541, "AUD")) == nil)
    #expect(money(2000).minus(money(541, "USD", 3)) == nil)
    #expect(money(Int.min).minus(money(1)) == nil, "an overflow is nil, not a wrong amount")
  }

  @Test func isUnderWholeUnitsOfItsCurrency() {
    #expect(money(999).isUnder(wholeUnits: 10) == true)
    #expect(money(1000).isUnder(wholeUnits: 10) == false)
    #expect(money(9, "JPY", 0).isUnder(wholeUnits: 10) == true)
    #expect(money(1, "USD", 19).isUnder(wholeUnits: 10) == nil)
  }

  @Test func shareOfAWholeNeedsTheSameUnitAndAPositiveWhole() {
    #expect(money(500).share(of: money(2000)) == 0.25)
    #expect(money(500).share(of: money(0)) == nil)
    #expect(money(500).share(of: money(2000, "AUD")) == nil)
  }
}

@Suite struct UsageSpendTests {
  private func read(_ text: String) throws -> UsageSpend? {
    let object = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
    return object.flatMap { UsageSpend(object: $0) }
  }

  @Test func readsTheWireEvent() throws {
    let event = try #require(
      try read(
        """
        {"type":"usage-spend","source":"claude-subscription","fetched_at":1794390000,"enabled":true,
         "used":{"amount_minor":541,"currency":"USD","exponent":2},"capped":true,
         "limit":{"amount_minor":2000,"currency":"USD","exponent":2},"limit_hit":false,
         "balance":{"amount_minor":9932,"currency":"USD","exponent":2},"severity":"normal",
         "failed_at":1794390100,"error":"rate-limited","unknown_key":1}
        """))
    #expect(event.source == "claude-subscription" && event.fetchedAt == fetched)
    #expect(event.enabled == true && event.capped == true && event.limitHit == false)
    #expect(event.used == money(541) && event.limit == money(2000) && event.balance == money(9932))
    #expect(event.severity == "normal" && event.error == "rate-limited")
    #expect(event.failedAt == fetched.addingTimeInterval(100))
  }

  @Test func needsASourceAndAFetchTime() throws {
    #expect(try read("{\"type\":\"usage-spend\",\"fetched_at\":1}") == nil)
    #expect(try read("{\"type\":\"usage-spend\",\"source\":\"s\"}") == nil)
    #expect(try read("{\"source\":\"\",\"fetched_at\":1}") == nil)
  }

  @Test func aFigureOfTheWrongTypeIsAbsentNeverZero() throws {
    let event = try #require(
      try read(
        """
        {"source":"s","fetched_at":1794390000,"enabled":"yes","used":541,
         "limit":{"amount_minor":"2000","currency":"USD","exponent":2},
         "balance":{"amount_minor":9932,"exponent":2},"severity":3,"capped":1}
        """))
    #expect(event.enabled == nil && event.used == nil && event.limit == nil && event.balance == nil)
    #expect(event.severity == nil && event.capped == nil)
  }

  @Test func theNewestFetchWinsPerSourceAndATieGoesToTheLaterArrival() {
    let older = spend(used: money(1))
    var newer = spend(used: money(2))
    newer.fetchedAt = fetched.addingTimeInterval(10)
    #expect(UsageSpend.keeping(newer, over: older) == newer)
    #expect(UsageSpend.keeping(older, over: newer) == newer, "a slower session does not win")
    let tie = spend(used: money(3))
    #expect(UsageSpend.keeping(tie, over: older) == tie)
    #expect(UsageSpend.keeping(older, over: nil) == older)
    var other = spend(used: money(9))
    other.source = "other"
    #expect(UsageSpend.keeping(other, over: newer) == other, "another source is its own")
  }

  @Test func theCapIsReachedByTheEndpointsWordOrByTheFigures() {
    #expect(spend(limitHit: true).capReached)
    #expect(spend(used: money(2000)).capReached)
    #expect(spend(used: money(2500)).capReached)
    #expect(!spend().capReached)
    #expect(!spend(used: money(5000), limit: money(3000, "AUD")).capReached, "another currency")
    #expect(!spend(used: money(5), limit: money(0)).capReached, "a zero limit is no cap")
  }

  @Test func aCapThatCantBeReadIsNotAnUncappedAccount() {
    #expect(spend(limit: nil).capUnreadable)
    #expect(!spend(capped: false, limit: nil).capUnreadable)
    #expect(!spend(capped: nil, limit: nil).capUnreadable)
  }
}

@Suite struct ExtraUsageRowTests {
  @Test func aCappedSpendSaysWhatIsLeftThisMonth() {
    let capped = row(spend())
    #expect(capped.state == .capped)
    #expect(capped.text == "US$5.41 of US$20.00 this month \u{00B7} US$14.59 left")
    #expect(capped.bar == 0.2705)
    #expect(capped.cue == .normal && !capped.isStale && !capped.couldntUpdate)
  }

  @Test func underAFifthLeftTurnsOrange() {
    #expect(row(spend(used: money(1500))).cue == .normal, "a quarter left")
    #expect(row(spend(used: money(1600))).cue == .normal, "exactly a fifth is not under it")
    #expect(row(spend(used: money(1601))).cue == .orange)
    #expect(row(spend(used: money(1700))).cue == .orange, "15% left")
  }

  @Test func aSeverityOtherThanNormalTurnsItOrange() {
    #expect(row(spend(severity: "warning")).cue == .orange)
    #expect(row(spend(severity: nil)).cue == .normal)
  }

  @Test func noCapIsNotInvented() {
    let free = row(spend(capped: false, limit: nil))
    #expect(free.state == .noCap && free.text == "US$5.41 this month \u{00B7} no cap")
    #expect(free.bar == nil)
    let unknown = row(spend(capped: nil, limit: nil))
    #expect(unknown.state == .noCap && unknown.text == "US$5.41 this month")
  }

  @Test func theCapReachedIsRedAndFull() {
    let reached = row(spend(used: money(2000), severity: "critical", limitHit: true))
    #expect(reached.state == .capReached && reached.cue == .red && reached.bar == 1)
    #expect(reached.text == "US$20.00 of US$20.00 \u{00B7} cap reached")
    let bare = row(spend(limit: nil, limitHit: true))
    #expect(bare.text == "US$5.41 \u{00B7} cap reached")
  }

  @Test func theEndpointsWordThatTheCapIsReachedStandsWithoutTheSpend() {
    let withLimit = row(spend(used: nil, limit: money(2000), limitHit: true))
    #expect(withLimit.state == .capReached && withLimit.cue == .red && withLimit.bar == 1)
    #expect(withLimit.text == "Cap of US$20.00 reached")
    let bare = row(spend(used: nil, capped: nil, limit: nil, limitHit: true))
    #expect(bare.state == .capReached && bare.text == "Cap reached" && bare.cue == .red)
  }

  @Test func aCapThatCantBeReadSaysSo() {
    let unreadable = row(spend(limit: nil))
    #expect(unreadable.state == .capUnreadable && unreadable.bar == nil)
    #expect(unreadable.text == "US$5.41 this month \u{00B7} capped, amount unknown")
    #expect(unreadable.cue == .normal, "unknown is never orange")
  }

  @Test func offAndUnknownAreGrey() {
    let off = row(spend(enabled: false, used: nil, capped: nil, limit: nil))
    #expect(off.state == .off && off.text == "Extra usage off" && off.cue == .grey && off.bar == nil)
    let unknown = row(spend(used: nil, capped: nil, limit: nil))
    #expect(unknown.state == .noFigures && unknown.cue == .grey && unknown.bar == nil)
    #expect(unknown.text == "Extra usage on \u{00B7} spend unknown")
    let nothing = row(spend(enabled: nil, used: nil, capped: nil, limit: nil))
    #expect(nothing.text == "Extra usage \u{2014}" && nothing.cue == .grey)
  }

  @Test func aLimitInAnotherCurrencyHasNoLeftAndNoBar() {
    let mixed = row(spend(limit: money(3000, "AUD")))
    #expect(mixed.text == "US$5.41 of A$30.00 this month" && mixed.bar == nil && mixed.cue == .normal)
  }

  @Test func noFiguresYetShowsADashAndNoRowForAnApiKey() {
    let none = row(nil)
    #expect(none.state == .noFigures && none.text == "Extra usage \u{2014}" && none.cue == .grey)
    let hidden = ExtraUsageRow.make(spend: spend(), providerReportsFigures: false, now: fetched)
    #expect(hidden.state == .hidden && hidden.text.isEmpty && hidden.balance == nil)
    let shown = ExtraUsageRow.make(spend: spend(), providerReportsFigures: true, now: fetched)
    #expect(shown.state == .capped)
    #expect(ExtraUsageRow.make(spend: nil, providerReportsFigures: nil, now: fetched).state == .noFigures)
  }

  @Test func figuresOverAnHourOldAreGreyAndSayAsOf() {
    let fresh = row(spend(used: money(2000), limitHit: true), after: 3600)
    #expect(!fresh.isStale && fresh.cue == .red, "an hour exactly is not over")
    let stale = row(spend(used: money(2000), limitHit: true), after: 3601)
    #expect(stale.isStale && stale.cue == .grey && stale.asOf == "09:40 REY")
    #expect(stale.text == "US$20.00 of US$20.00 \u{00B7} cap reached \u{00B7} as of 09:40 REY")
  }

  @Test func aFailedFetchSaysCouldntUpdateWithItsReason() {
    let failed = row(spend(failedAt: fetched.addingTimeInterval(30), error: "rate-limited"))
    #expect(failed.couldntUpdate && failed.failureHelp == "rate-limited")
    #expect(failed.text.hasSuffix("\u{00B7} couldn't update"))
    let both = row(
      spend(failedAt: fetched.addingTimeInterval(30), error: "network"), after: 7200)
    #expect(both.text.hasSuffix("as of 09:40 REY \u{00B7} couldn't update"))
  }

  @Test func theBalanceIsAPlaceholderUntilTheEndpointGivesOne() throws {
    let none = try #require(row(spend()).balance)
    #expect(none.text == "Balance \u{2014}" && none.cue == .grey && none.isPlaceholder)
    #expect(none.link == ExtraUsageRow.balanceLink && none.help == ExtraUsageRow.balancePlaceholderHelp)
    #expect(ExtraUsageRow.balanceLink.absoluteString == "https://claude.ai/settings/usage")
    let known = try #require(row(spend(balance: money(9932))).balance)
    #expect(known.text == "Balance US$99.32" && known.cue == .normal && !known.isPlaceholder)
    #expect(known.link == nil && known.help == nil)
  }

  @Test func theBalanceIsOrangeUnderTenUnits() throws {
    #expect(try #require(row(spend(balance: money(999))).balance).cue == .orange)
    #expect(try #require(row(spend(balance: money(1000))).balance).cue == .normal)
    #expect(try #require(row(spend(balance: money(0))).balance).text == "Balance US$0.00")
  }
}
