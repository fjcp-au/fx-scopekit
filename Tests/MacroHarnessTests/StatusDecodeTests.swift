import Foundation
import MacsSharedCore
import Testing

@testable import MacroHarness

/// The agent and worker states design (2026-12-01): `status` on the wire, and the fallbacks.
struct StatusDecodeTests {
  @Test func aSummaryCarriesItsStatusAndFallsBackToToday() {
    let sent = HarnessSessionSummary(object: ["state": "idle", "status": "asleep"])
    #expect(sent.status == .asleep)
    #expect(sent.agentStatus == .asleep)
    let old = HarnessSessionSummary(object: ["state": "approval"])
    #expect(old.status == nil)
    #expect(old.agentStatus == .needsApproval)
    let future = HarnessSessionSummary(object: ["state": "idle", "status": "later-state"])
    #expect(future.agentStatus == .unknown)
  }

  @Test func theFallbackUsesTheEndingAndTheMail() {
    let ending = HarnessSessionSummary(object: ["state": "working", "agent_ending": "restarting"])
    #expect(ending.agentStatus == .restarting)
    let stopped = HarnessSessionSummary(
      object: ["state": "idle", "mail": 1, "stop": ["state": "stopped"]])
    #expect(stopped.agentStatus == .stoppedHasMail)
  }

  @Test func aConversationItemCarriesStatusAndMail() {
    let item = HarnessConversation(object: [
      "location": "/x", "id": "a", "stamp": "a", "short": "a", "active_elsewhere": false,
      "status": "stopped-has-mail", "mail": 2,
    ])
    #expect(item?.status == .stoppedHasMail)
    #expect(item?.mail == 2)
    let bare = HarnessConversation(object: [
      "location": "/x", "id": "a", "stamp": "a", "short": "a", "active_elsewhere": false,
    ])
    #expect(bare?.status == nil)
    #expect(bare?.mail == nil)
  }

  @Test func aShellAndAWorkerCarryTheirStatus() {
    let shell = HarnessShell(object: [
      "name": "1", "sandboxed": true, "busy": true, "status": "needs-approval",
    ])
    #expect(shell?.workerStatus == .needsApproval)
    let old = HarnessShell(object: ["name": "1", "sandboxed": true, "busy": true])
    #expect(old?.workerStatus == .running)
    let idle = HarnessShell(object: ["name": "2", "sandboxed": true, "busy": false])
    #expect(idle?.workerStatus == .idle)
  }

  @Test func aTickNamesTheWorkersThatWroteOutput() {
    let message = HarnessMessage(
      line: #"{"type":"output-ticks","sessions":["s1"],"workers":["w1",3,"w2"]}"#)
    #expect(message == .outputTicks(sessions: ["s1"], workers: ["w1", "w2"]))
    let old = HarnessMessage(line: #"{"type":"output-ticks","sessions":["s1"]}"#)
    #expect(old == .outputTicks(sessions: ["s1"]))
  }
}
