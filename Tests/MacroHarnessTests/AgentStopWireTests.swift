import Foundation
import MacsSharedCore
import Testing

@testable import MacroHarness

/// The summary's `stop` (fx-microprotocol 7.1.0, `docs/agent-stop.md`).
struct AgentStopWireTests {
  @Test func aPendingStopIsRead() {
    let summary = HarnessSessionSummary(object: [
      "stop": ["state": "pending", "by": "felix", "at": "2026-11-29 15:04:05+11:00"]
    ])
    #expect(summary.stop?.state == .pending)
    #expect(summary.stop?.by == "felix")
    #expect(summary.stop?.at != nil)
  }

  @Test func aStoppedAgentIsRead() {
    let summary = HarnessSessionSummary(object: [
      "stop": ["state": "stopped", "by": "arch/engineer/2026-11-29-101010"]
    ])
    #expect(summary.stop?.state == .stopped)
    #expect(summary.stop?.by == "arch/engineer/2026-11-29-101010")
    #expect(summary.stop?.at == nil)
  }

  @Test func theClientRequestsAreTypeAndAgent() throws {
    let stop = HarnessRequest.stopAfterTurn(agent: "arch/engineer")
    let carry = HarnessRequest.carryOn(agent: "arch/engineer")
    for (request, type) in [(stop, "stop-after-turn"), (carry, "carry-on")] {
      let data = Data(request.wireLine(req: nil).utf8)
      let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: String])
      #expect(object == ["type": type, "agent": "arch/engineer"])
    }
    #expect(stop.session == nil)
    #expect(carry.session == nil)
  }

  @Test func noStopIsNil() {
    #expect(HarnessSessionSummary(object: [:]).stop == nil)
  }

  @Test func anUnknownStateIsKept() {
    let summary = HarnessSessionSummary(object: ["stop": ["state": "later", "by": "felix"]])
    #expect(summary.stop?.state == .other("later"))
  }
}
