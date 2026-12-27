import Foundation
import MacroHarness
import MacsSharedCore
import Testing

/// The harness's own `usage-spend` line (fx-microprotocol 6.9.0): account-wide, with no
/// `session`, sent after `hello` and on each newer set. It is decoded here, as MICA's session
/// event is in MicroProtocol.
struct UsageSpendHarnessTests {
  private let line =
    #"{"type":"usage-spend","source":"claude-subscription","fetched_at":1794390000,"enabled":true,"used":{"amount_minor":541,"currency":"USD","exponent":2},"capped":true,"limit":{"amount_minor":2000,"currency":"USD","exponent":2},"balance":{"amount_minor":9932,"currency":"USD","exponent":2},"severity":"normal"}"#

  @Test func theLineDecodesWithItsMoney() throws {
    guard case .usageSpend(let spend)? = HarnessMessage(line: line) else {
      Issue.record("not a usage-spend")
      return
    }
    #expect(spend.source == "claude-subscription")
    #expect(spend.used?.display == "US$5.41" && spend.limit?.display == "US$20.00")
    #expect(spend.balance?.display == "US$99.32")
    #expect(spend.fetchedAt == Date(timeIntervalSince1970: 1_794_390_000))
  }

  @Test func itBelongsToNoSession() {
    #expect(HarnessMessage(line: line)?.session == nil)
  }

  @Test func aLineWithoutASourceOrAFetchTimeIsSkipped() {
    for text in [
      #"{"type":"usage-spend","fetched_at":1}"#, #"{"type":"usage-spend","source":"s"}"#,
    ] {
      if case .usageSpend? = HarnessMessage(line: text) { Issue.record("decoded: \(text)") }
    }
  }

  @Test func theRowDrawnFromItSaysWhatIsLeft() throws {
    guard case .usageSpend(let spend)? = HarnessMessage(line: line) else {
      Issue.record("not a usage-spend")
      return
    }
    let row = ExtraUsageRow.make(
      spend: spend, now: spend.fetchedAt.addingTimeInterval(30),
      timeZone: TimeZone(identifier: "Australia/Melbourne")!)
    #expect(row.text == "US$5.41 of US$20.00 this month \u{00B7} US$14.59 left")
    #expect(row.balance?.text == "Balance US$99.32")
  }
}
