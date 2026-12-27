import Foundation
@testable import MacroHarness
import Testing

/// What an agent will start with (fx-microprotocol `docs/starts-with.md`): `starts_with` on a
/// conversation item and on an asleep file session's summary, and the summary's top-level
/// `starred`, against mitp's fixture `docs/fixtures/starts-with.jsonl` (copied as
/// `Fixtures/starts-with.jsonl`, kept equal to it by `AuditFixtureDriftTests`).
struct StartsWithTests {
  /// The `wire` of each fixture line whose `link` is `link`, in order, as the file's JSON.
  private func wires(_ link: String) throws -> [[String: Any]] {
    let url = try #require(
      Bundle.module.url(forResource: "starts-with", withExtension: "jsonl", subdirectory: "Fixtures"))
    let text = try String(contentsOf: url, encoding: .utf8)
    return try text.split(separator: "\n").compactMap { line in
      let object = try JSONSerialization.jsonObject(with: Data(line.utf8))
      let row = try #require(object as? [String: Any])
      guard row["link"] as? String == link else { return nil }
      return row["wire"] as? [String: Any]
    }
  }

  private static var item: [String: Any] {
    [
      "location": "/work/arch", "id": "2026-11-27-110500+0800",
      "stamp": "2026-11-27-110500+0800", "short": "11:05", "active_elsewhere": false,
    ]
  }

  private func conversation(_ extra: [String: Any]) -> HarnessConversation? {
    HarnessConversation(object: Self.item.merging(extra) { _, new in new })
  }

  // MARK: The type

  @Test func theTypeDecodesItsFixtureLines() throws {
    let types = try wires("starts-with").map(HarnessStartsWith.init(object:))
    #expect(
      types == [
        HarnessStartsWith(provider: "claude-code", model: "opus", tier: "large", account: "work"),
        HarnessStartsWith(provider: "anthropic", model: "sonnet"),
      ])
    #expect(types.allSatisfy { !$0.isEmpty })
  }

  @Test func aMissingProviderOrModelReadsAsEmptyAndAMissingTierOrAccountAsNil() {
    let none = HarnessStartsWith(object: [:])
    #expect(none == HarnessStartsWith())
    #expect(none.isEmpty)
    let odd = HarnessStartsWith(
      object: ["provider": 4, "model": NSNull(), "tier": "", "account": [String]()])
    #expect(odd == HarnessStartsWith())
    let newer = HarnessStartsWith(
      object: ["provider": "claude-code", "model": "opus", "effort": "high"])
    #expect(newer == HarnessStartsWith(provider: "claude-code", model: "opus"))
    #expect(!newer.isEmpty)
  }

  @Test func everyTextIsUntrusted() {
    let hostile = HarnessStartsWith(
      object: [
        "provider": "claude\u{0007}-code", "model": "op\u{1B}us",
        "tier": "large\n", "account": String(repeating: "a", count: 80),
      ])
    #expect(hostile.provider == "claude-code")
    #expect(hostile.model == "opus")
    #expect(hostile.tier == "large")
    #expect(hostile.account == String(repeating: "a", count: 32))
  }

  // MARK: A conversation item

  @Test func anItemCarriesItsStartsWith() throws {
    let item = try #require(
      conversation([
        "starts_with": ["provider": "claude-code", "model": "opus", "tier": "large"],
        "starred": true,
      ]))
    #expect(
      item.startsWith == HarnessStartsWith(provider: "claude-code", model: "opus", tier: "large"))
    #expect(item.isStarred)
  }

  @Test func anItemWithoutOneOrWithAWrongOneHasNil() throws {
    #expect(try #require(conversation([:])).startsWith == nil)
    #expect(try #require(conversation(["starts_with": "opus"])).startsWith == nil)
    #expect(try #require(conversation(["starts_with": NSNull()])).startsWith == nil)
  }

  @Test func theFieldIsPartOfAnItemsEquality() throws {
    let plain = try #require(conversation([:]))
    let with = try #require(conversation(["starts_with": ["provider": "p", "model": "m"]]))
    #expect(plain != with)
  }

  // MARK: A file session's summary

  @Test func anAsleepSummaryWithAConversationCarriesStartsWithAndStarred() throws {
    let summary = HarnessSessionSummary(object: try #require(wires("summary").first))
    #expect(summary.isAgentAsleep)
    #expect(
      summary.startsWith
        == HarnessStartsWith(provider: "claude-code", model: "opus", tier: "large"))
    #expect(summary.isStarred)
    #expect(summary.agentIsStarred, "asleep, so the top-level starred is the agent's")
  }

  @Test func anAsleepSummaryWithNoConversationHasTheDefaultsAndNoStar() throws {
    let summary = HarnessSessionSummary(object: try #require(wires("summary").dropFirst().first))
    #expect(summary.conversation == nil)
    #expect(
      summary.startsWith
        == HarnessStartsWith(
          provider: "claude-code", model: "opus", tier: "large", account: "work"))
    #expect(!summary.isStarred)
  }

  @Test func aSummaryThatCouldNotResolveHasNeitherField() throws {
    let summary = HarnessSessionSummary(object: try #require(wires("summary").dropFirst(2).first))
    #expect(summary.isAgentAsleep)
    #expect(summary.startsWith == nil)
    #expect(!summary.isStarred)
  }

  @Test func anAwakeSummaryHasTheLiveOnesUnderTheAgentSummary() throws {
    let summary = HarnessSessionSummary(object: try #require(wires("summary").last))
    #expect(!summary.isAgentAsleep)
    #expect(summary.startsWith == nil)
    #expect(!summary.isStarred)
    #expect(summary.agentSummary?.isStarred == true)
    #expect(summary.agentIsStarred)
  }

  @Test func anOlderHarnessSendsNeitherAndTheFieldIsPartOfEquality() {
    #expect(HarnessSessionSummary(object: ["agent": "asleep"]).startsWith == nil)
    #expect(
      HarnessSessionSummary(startsWith: HarnessStartsWith(provider: "p", model: "m"))
        != HarnessSessionSummary())
  }
}
