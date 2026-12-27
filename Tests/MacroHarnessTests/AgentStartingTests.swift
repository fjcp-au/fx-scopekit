import Foundation
import MacroHarness
import Testing

/// Agents starting agents (fx-microprotocol 5.3.0, `docs/agent-starting.md`): the role, and
/// a summary's `starter` and `role`.
@Suite struct AgentStartingTests {
  // MARK: The role

  @Test func theRolesAreTheDocumentedNamesAndAnUnknownOneIsOther() {
    #expect(
      HarnessAgentRole.allCases.map(\.wire) == ["coding", "design", "review", "other"])
    #expect(HarnessAgentRole(wire: "coding") == .coding)
    #expect(HarnessAgentRole(wire: "design") == .design)
    #expect(HarnessAgentRole(wire: "review") == .review)
    #expect(HarnessAgentRole(wire: "other") == .other)
    #expect(HarnessAgentRole(wire: "planning") == .other)
    #expect(HarnessAgentRole(wire: "") == .other)
  }

  // MARK: The summary

  @Test func aSummaryCarriesTheStarterAndTheRole() {
    let summary = HarnessSessionSummary(object: [
      "state": "working", "starter": "arch/arch", "role": "review",
    ])
    #expect(summary.starter == "arch/arch")
    #expect(summary.role == .review)
    #expect(summary.wasStartedByAgent)
    #expect(!summary.wasStartedByHuman)
    let human = HarnessSessionSummary(object: ["starter": "felix", "role": "coding"])
    #expect(human.starter == HarnessSessionSummary.starterHuman)
    #expect(human.wasStartedByHuman)
    #expect(!human.wasStartedByAgent)
  }

  @Test func aSummaryWithoutThemHasNeither() {
    let summary = HarnessSessionSummary(object: ["state": "idle"])
    #expect(summary.starter == nil)
    #expect(summary.role == nil)
    #expect(!summary.wasStartedByHuman && !summary.wasStartedByAgent)
    let wrong = HarnessSessionSummary(object: ["starter": 3, "role": ["x"]])
    #expect(wrong.starter == nil && wrong.role == nil, "a field of the wrong type reads as absent")
    #expect(summary != HarnessSessionSummary(state: "idle", starter: "felix"))
  }

  @Test func aRoleANewerBuildSendsReadsAsOther() {
    let summary = HarnessSessionSummary(object: ["starter": "arch/arch", "role": "planning"])
    #expect(summary.role == .other)
  }

  @Test func theSummaryInASessionLineCarriesThem() throws {
    let line =
      #"{"type":"session-updated","session":"s5","summary":{"state":"idle","starter":"felix","role":"design"}}"#
    guard case .sessionUpdated(_, let summary)? = HarnessMessage(line: line) else {
      Issue.record("not a session-updated")
      return
    }
    #expect(summary.starter == "felix")
    #expect(summary.role == .design)
  }
}
