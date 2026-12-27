import Foundation
import MacroHarness
import Testing

/// A session summary's `pending` (the open approval gate's command and ask id) and
/// `output_at` (the time of MICA's last line), which a phone reads from the `sessions` list
/// without attaching: decoded leniently, so an older harness gives nil and a malformed
/// value reads as absent, never a failure of the whole summary.
@Suite struct SummaryPendingTests {
  private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

  @Test func bothFieldsDecode() {
    let summary = HarnessSessionSummary(object: [
      "state": "approval", "gate": "approve", "title": "maha",
      "pending": ["command": "run-shell-unsandboxed: brew upgrade", "ask": "1794481363814"],
      "output_at": "2026-11-20T12:50:00+11:00",
    ])
    #expect(
      summary.pending
        == HarnessPendingApproval(
          command: "run-shell-unsandboxed: brew upgrade", ask: "1794481363814"))
    #expect(summary.outputAt == date("2026-11-20T12:50:00+11:00"))
    #expect(summary.state == "approval")
    #expect(summary.title == "maha")
    let now = date("2026-11-20T12:55:00+11:00")
    #expect(summary.secondsSinceOutput(now: now) == 300)
  }

  @Test func neitherFieldIsNil() {
    let summary = HarnessSessionSummary(object: ["state": "idle", "title": "maha"])
    #expect(summary.pending == nil)
    #expect(summary.outputAt == nil)
    #expect(summary.secondsSinceOutput(now: Date()) == nil)
    #expect(summary == HarnessSessionSummary(state: "idle", title: "maha"))
  }

  @Test func pendingAlone() {
    let summary = HarnessSessionSummary(object: [
      "state": "approval", "pending": ["command": "ls", "ask": "7"],
    ])
    #expect(summary.pending == HarnessPendingApproval(command: "ls", ask: "7"))
    #expect(summary.outputAt == nil)
  }

  @Test func outputAtAlone() {
    let summary = HarnessSessionSummary(object: ["output_at": "2026-11-20T12:50:00+11:00"])
    #expect(summary.pending == nil)
    #expect(summary.outputAt == date("2026-11-20T12:50:00+11:00"))
  }

  @Test func outputAtReadsTheFormsTheHarnessWrites() {
    let expected = date("2026-11-20T01:50:00Z")
    for text in [
      "2026-11-20T01:50:00Z", "2026-11-20T12:50:00+11:00", "2026-11-20 12:50:00+11:00",
      "2026-11-20T12:50:00.000+11:00", "2026-11-20 01:50:00.250Z",
    ] {
      let summary = HarnessSessionSummary(object: ["output_at": text])
      let at = summary.outputAt
      #expect(at != nil, "\(text)")
      if let at { #expect(abs(at.timeIntervalSince(expected)) < 1, "\(text)") }
    }
  }

  @Test func aBadOutputAtReadsAsAbsentAndKeepsTheRest() {
    let bads: [Any] = ["yesterday", "", "2026-11-20", "12:50:00", 5, true, ["a"], NSNull()]
    for bad in bads {
      let summary = HarnessSessionSummary(object: [
        "state": "working", "pending": ["command": "ls", "ask": "7"], "output_at": bad,
      ])
      #expect(summary.outputAt == nil, "\(bad)")
      #expect(summary.state == "working")
      #expect(summary.pending == HarnessPendingApproval(command: "ls", ask: "7"))
    }
  }

  @Test func aBadPendingReadsAsAbsentAndKeepsTheRest() {
    let bad: [Any] = [
      "ls", 3, ["ls"], [String: Any](), ["command": "ls"], ["ask": "7"],
      ["command": 1, "ask": "7"], ["command": "ls", "ask": 7], ["command": "ls", "ask": ""],
      ["command": NSNull(), "ask": "7"],
    ]
    for value in bad {
      let summary = HarnessSessionSummary(object: [
        "state": "approval", "pending": value, "output_at": "2026-11-20T12:50:00+11:00",
      ])
      #expect(summary.pending == nil, "\(value)")
      #expect(summary.state == "approval")
      #expect(summary.outputAt == date("2026-11-20T12:50:00+11:00"))
    }
  }

  @Test func anEmptyCommandStillCountsAsAnOpenGate() {
    let summary = HarnessSessionSummary(object: ["pending": ["command": "", "ask": "9"]])
    #expect(summary.pending == HarnessPendingApproval(command: "", ask: "9"))
  }

  @Test func secondsSinceOutputIsNeverNegative() {
    let at = date("2026-11-20T12:50:00+11:00")
    let summary = HarnessSessionSummary(outputAt: at)
    #expect(summary.secondsSinceOutput(now: at.addingTimeInterval(-5)) == 0)
    #expect(summary.secondsSinceOutput(now: at.addingTimeInterval(90)) == 90)
  }

  @Test func theInitTakesBothByLabel() {
    let pending = HarnessPendingApproval(command: "ls", ask: "7")
    let at = date("2026-11-20T12:50:00+11:00")
    let summary = HarnessSessionSummary(state: "approval", pending: pending, outputAt: at)
    #expect(summary.pending == pending)
    #expect(summary.outputAt == at)
    #expect(summary != HarnessSessionSummary(state: "approval"))
  }

  @Test func aFileSessionsAgentSummaryCarriesThem() {
    let summary = HarnessSessionSummary(object: [
      "path": "notes.md", "agent": "awake",
      "agent_summary": [
        "state": "approval", "pending": ["command": "ls", "ask": "7"],
        "output_at": "2026-11-20T12:50:00+11:00",
      ],
    ])
    #expect(summary.agentSummary?.pending == HarnessPendingApproval(command: "ls", ask: "7"))
    #expect(summary.agentSummary?.outputAt == date("2026-11-20T12:50:00+11:00"))
    #expect(summary.pending == nil)
  }

  @Test func itComesThroughASessionUpdatedEvent() {
    let line =
      #"{"type":"session-updated","session":"s5","summary":{"state":"approval","gate":"approve","pending":{"command":"ls","ask":"7"},"output_at":"2026-11-20T12:50:00+11:00"}}"#
    guard case .sessionUpdated(_, let summary)? = HarnessMessage(line: line) else {
      Issue.record("not a session-updated")
      return
    }
    #expect(summary.pending == HarnessPendingApproval(command: "ls", ask: "7"))
    #expect(summary.outputAt == date("2026-11-20T12:50:00+11:00"))
  }
}
