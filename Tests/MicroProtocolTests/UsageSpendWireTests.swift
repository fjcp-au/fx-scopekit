import Foundation
import Testing

import MacsSharedCore
import MicroProtocol

/// `usage-spend` (fx-microprotocol 6.9.0, `docs/usage-limits.md`): the account's extra usage as
/// a last-value event beside `usage-limits`. The fixture is `usage-spend.jsonl`, copied from the
/// owner into `Fixtures/v2/` (checked by `FixtureDriftTests`): each line is a usage response
/// (`body`) and the event it makes (`wire`, null when it makes none).
@MainActor
struct UsageSpendWireTests {
  private struct Case {
    let name: String
    let wire: [String: Any]?
    let line: String?
  }

  private func cases() throws -> [Case] {
    let url = try WireTests.fixture("v2").appendingPathComponent("usage-spend.jsonl")
    let text = try String(contentsOf: url, encoding: .utf8)
    return try text.split(separator: "\n").map { raw in
      let object = try #require(
        try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
      let wire = object["wire"] as? [String: Any]
      let line = try wire.map {
        String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self)
      }
      return Case(name: object["case"] as? String ?? "?", wire: wire, line: line)
    }
  }

  private func spend(_ prefix: String) throws -> UsageSpend {
    let found = try #require(try cases().first { $0.name.hasPrefix(prefix) }, "\(prefix)")
    let line = try #require(found.line)
    guard case .usageSpend(let spend)? = MicaMessage(line: line) else {
      Issue.record("\(prefix): not a usage-spend")
      return UsageSpend(source: "", fetchedAt: .distantPast)
    }
    return spend
  }

  @Test func everyEventTheFixtureMakesDecodes() throws {
    var decoded = 0
    for item in try cases() {
      guard let wire = item.wire, let line = item.line else { continue }
      guard case .usageSpend(let spend)? = MicaMessage(line: line) else {
        Issue.record("\(item.name): did not decode")
        continue
      }
      decoded += 1
      #expect(spend.source == wire["source"] as? String, "\(item.name)")
      #expect(spend.enabled == wire["enabled"] as? Bool, "\(item.name)")
      #expect(spend.capped == wire["capped"] as? Bool, "\(item.name)")
      #expect(spend.limitHit == wire["limit_hit"] as? Bool, "\(item.name)")
      #expect(spend.severity == wire["severity"] as? String, "\(item.name)")
      #expect((spend.used != nil) == (wire["used"] != nil), "\(item.name): used")
      #expect((spend.limit != nil) == (wire["limit"] != nil), "\(item.name): limit")
      #expect((spend.balance != nil) == (wire["balance"] != nil), "\(item.name): balance")
    }
    #expect(decoded > 10)
  }

  @Test func theNamedCases() throws {
    let capped = try spend("current shape, capped, balance null")
    #expect(capped.used?.display == "US$5.41" && capped.limit?.display == "US$20.00")
    #expect(capped.balance == nil && capped.capped == true && !capped.capReached)

    let free = try spend("current shape, no cap")
    #expect(free.capped == false && free.limit == nil && free.balance?.display == "US$99.32")

    let reached = try spend("current shape, the cap reached")
    #expect(reached.capReached && reached.severity == "critical")

    let off = try spend("current shape, off")
    #expect(off.enabled == false && off.used == nil)

    let mixed = try spend("current shape, a limit in another currency")
    #expect(mixed.limit?.currency == "AUD" && !mixed.capReached)

    let wrong = try spend("current shape, every figure the wrong type")
    #expect(wrong.enabled == nil && wrong.used == nil && wrong.limit == nil && wrong.balance == nil)

    let legacyCapped = try spend("legacy shape, capped")
    #expect(legacyCapped.used == Money(amountMinor: 541, currency: "USD", exponent: 2))

    let unreadable = try spend("legacy shape, no currency")
    #expect(unreadable.capUnreadable && unreadable.used == nil)
  }

  @Test func aSessionEventDecodesAndOneWithoutASourceDoesNot() {
    let line =
      #"{"type":"usage-spend","source":"claude-subscription","fetched_at":1794390000,"enabled":false}"#
    #expect(
      MicaMessage(line: line)
        == .usageSpend(
          UsageSpend(
            source: "claude-subscription", fetchedAt: Date(timeIntervalSince1970: 1_794_390_000),
            enabled: false)))
    if case .usageSpend? = MicaMessage(line: #"{"type":"usage-spend","fetched_at":1}"#) {
      Issue.record("a line without a source decoded")
    }
  }

  @Test func theTranscriptKeepsTheNewestByFetchTime() {
    let t = MicaTranscript()
    t.started()
    #expect(t.usageSpend == nil)
    func line(_ fetched: Int, _ minor: Int) -> MicaMessage {
      MicaMessage(
        line:
          "{\"type\":\"usage-spend\",\"source\":\"s\",\"fetched_at\":\(fetched),\"used\":{\"amount_minor\":\(minor),\"currency\":\"USD\",\"exponent\":2}}"
      )!
    }
    t.apply(.message(line(200, 2)))
    t.apply(.message(line(100, 1)))
    #expect(t.usageSpend?.used?.amountMinor == 2, "a slower session's older figures lose")
    t.apply(.message(line(300, 3)))
    #expect(t.usageSpend?.used?.amountMinor == 3)
    t.apply(.message(line(300, 4)))
    #expect(t.usageSpend?.used?.amountMinor == 4, "a tie goes to the later arrival")
  }

  @Test func theBoardKeepsTheNewestPerSource() {
    let board = UsageSpendBoard()
    func payload(_ source: String, _ fetched: Int) -> String {
      "{\"type\":\"usage-spend\",\"source\":\"\(source)\",\"fetched_at\":\(fetched),\"enabled\":true}"
    }
    #expect(board.receive(payload: payload("a", 100)))
    #expect(!board.receive(payload: payload("a", 50)), "older: no change")
    #expect(board.receive(payload: payload("b", 10)))
    #expect(board.receive(payload: payload("a", 200)))
    #expect(board.newest.map(\.source) == ["a", "b"])
    #expect(board.spends["a"]?.fetchedAt == Date(timeIntervalSince1970: 200))
    #expect(!board.receive(payload: "{\"type\":\"usage-limits\"}"))
    #expect(!board.receive(payload: "not json usage-spend"))

    let other = UsageSpendBoard()
    other.receive(payload: payload("a", 300))
    other.receive(payload: payload("c", 1))
    let across = UsageSpendBoard.newest(across: [board, other])
    #expect(across.map(\.source) == ["a", "b", "c"])
    #expect(across.first?.fetchedAt == Date(timeIntervalSince1970: 300))
  }
}
