import Foundation
import Testing

@testable import MacroHarness
@testable import MacsSharedCore

/// The summary's `tool` (item 140832): true while a tool call is open, sent only when true.
struct SummaryToolTests {
  @Test func aSummaryWithToolTrueHasAnOpenCall() {
    #expect(HarnessSessionSummary(object: ["tool": true]).tool)
  }

  @Test func aSummaryWithoutItHasNone() {
    #expect(!HarnessSessionSummary(object: [:]).tool, "an older harness")
    #expect(!HarnessSessionSummary(object: ["tool": false]).tool)
  }

  @Test func aToolThatIsNotABooleanIsNone() {
    #expect(!HarnessSessionSummary(object: ["tool": "yes"]).tool)
  }

  @Test func theDefaultedInitParameterKeepsEveryCallerCompiling() {
    #expect(!HarnessSessionSummary(object: [:]).tool)
  }
}

/// The summary's `open_call` (item 114832) and the words it makes.
struct SummaryOpenCallTests {
  private func summary(_ openCall: Any?) -> HarnessSessionSummary {
    var object: [String: Any] = ["tool": true]
    if let openCall { object["open_call"] = openCall }
    return HarnessSessionSummary(object: object)
  }

  @Test func theFieldDecodes() {
    let s = summary(["tool": "release-gate", "call": "c17", "more": 2])
    #expect(s.openCall == OpenCall(tool: "release-gate", call: "c17", more: 2))
  }

  @Test func moreIsAbsentWhenNoneAreOpen() {
    #expect(summary(["tool": "run-shell", "call": "c1"]).openCall?.more == 0)
  }

  @Test func anOlderHarnessSendsNone() {
    #expect(summary(nil).openCall == nil)
    #expect(HarnessSessionSummary(object: [:]).openCall == nil)
  }

  @Test func aHalfFormedOrInvalidFieldIsNone() {
    #expect(summary(["tool": "release-gate"]).openCall == nil, "no call")
    #expect(summary(["call": "c1"]).openCall == nil, "no tool")
    #expect(summary(["tool": "Release Gate", "call": "c1"]).openCall == nil, "bad name")
    #expect(summary(["tool": "", "call": "c1"]).openCall == nil)
    #expect(summary(["tool": String(repeating: "a", count: 201), "call": "c1"]).openCall == nil)
    #expect(summary("release-gate").openCall == nil, "not an object")
  }

  @Test func aLongNameWithinMahasLimitIsKept() {
    let name = String(repeating: "a", count: 200)
    #expect(summary(["tool": name, "call": "c1"]).openCall?.tool == name)
  }

  @Test func aCallIdIsKeptWholeOrNotAtAll() {
    let id = String(repeating: "c", count: 200)
    #expect(summary(["tool": "a", "call": id]).openCall?.call == id)
    #expect(summary(["tool": "a", "call": id + "c"]).openCall == nil)
    #expect(summary(["tool": "a", "call": ""]).openCall == nil)
    #expect(summary(["tool": "a", "call": "c\n1"]).openCall == nil)
  }

  @Test func aBadMoreIsZero() {
    #expect(summary(["tool": "a", "call": "c", "more": -3]).openCall?.more == 0)
    #expect(summary(["tool": "a", "call": "c", "more": true]).openCall?.more == 0)
    #expect(summary(["tool": "a", "call": "c", "more": "2"]).openCall?.more == 0)
  }

  @Test func toolRunningNamesTheCall() {
    let one = OpenCall(tool: "release-gate", call: "c1")
    let three = OpenCall(tool: "release-gate", call: "c1", more: 2)
    #expect(AgentStatus.waitingOnWorker.displayName(openCall: one) == "Tool running: release-gate")
    #expect(
      AgentStatus.waitingOnWorker.displayName(spinning: true, openCall: three)
        == "Tool running: release-gate and 2 more")
    #expect(AgentStatus.waitingOnWorker.displayName(openCall: nil) == "Tool running")
  }

  @Test func otherStatesIgnoreTheCall() {
    let call = OpenCall(tool: "release-gate", call: "c1")
    #expect(AgentStatus.waitingOnAI.displayName(openCall: call) == "Waiting on AI")
    #expect(AgentStatus.waitingOnAI.displayName(spinning: true, openCall: call) == "AI output")
  }

  @Test func theWorkingLineWords() {
    #expect(AgentStatus.workingWords(openCall: nil) == "Running a tool…")
    #expect(
      AgentStatus.workingWords(openCall: OpenCall(tool: "run-shell", call: "c"))
        == "Running run-shell…")
    #expect(
      AgentStatus.workingWords(openCall: OpenCall(tool: "run-shell", call: "c", more: 1))
        == "Running run-shell and 1 more…")
  }
}
