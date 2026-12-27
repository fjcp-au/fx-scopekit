import Foundation
import MacsSharedCore
import Testing

@testable import MacroHarness

/// A listed conversation's `stop` (maha's `conversations` item, the inactive-agent stop design):
/// decoded as the summary's is, leniently, and nil from an older maha.
struct ConversationStopTests {
  private func item(_ extra: [String: Any] = [:]) -> [String: Any] {
    [
      "location": "/work", "id": "abc", "stamp": "2026-11-29-120000+0800", "short": "abc",
      "active_elsewhere": false,
    ]
      .merging(extra) { $1 }
  }

  @Test func aListedStoppedAgentKeepsItsStop() throws {
    let stop: [String: Any] = [
      "state": "stopped", "by": "felix", "at": "2026-11-29 20:00:00+08:00",
    ]
    let conversation = try #require(HarnessConversation(object: item(["stop": stop])))
    #expect(conversation.stop?.state == .stopped)
    #expect(conversation.stop?.by == "felix")
    #expect(conversation.stop?.at != nil)
  }

  @Test func aPendingStopIsKept() throws {
    let conversation = try #require(
      HarnessConversation(object: item(["stop": ["state": "pending", "by": "arch/x/1"]])))
    #expect(conversation.stop?.state == .pending)
    #expect(conversation.stop?.at == nil)
  }

  @Test func anUnknownStateAndAMissingByAreKept() throws {
    let conversation = try #require(
      HarnessConversation(object: item(["stop": ["state": "later"]])))
    #expect(conversation.stop?.state == .other("later"))
    #expect(conversation.stop?.by == "")
  }

  @Test func noStopOrOneThatIsNotAnObjectIsNil() throws {
    #expect(try #require(HarnessConversation(object: item())).stop == nil)
    #expect(try #require(HarnessConversation(object: item(["stop": "stopped"]))).stop == nil)
  }

  @Test func theSummaryStillReadsItsStopTheSameWay() {
    let summary = HarnessSessionSummary(object: ["stop": ["state": "stopped", "by": "felix"]])
    #expect(summary.stop == AgentStop(state: .stopped, by: "felix"))
  }
}
