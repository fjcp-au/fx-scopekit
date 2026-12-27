import Testing

@testable import MicroProtocol

/// The `limit` event's `account` (item 121617 scki-1; mitp 6.18.0).
struct LimitAccountEventTests {
  @Test func theLimitEventCarriesItsAccountToItsStatus() {
    let limit = MicaLimit(object: ["kind": "window", "account": "default"])
    #expect(limit.account == "default")
    #expect(limit.status.account == "default")
  }

  @Test func aLimitEventWithNoAccountHasNone() {
    #expect(MicaLimit(object: ["kind": "window"]).account == nil)
  }
}
