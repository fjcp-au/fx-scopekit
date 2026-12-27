import MacroHarness
import MacsSharedCore
import Testing

/// Each agent's one row (fx-agents-arch
/// `docs/designs/2026-12-07-142505-agents-tree-windows-layouts-design.md`, item 153919):
/// `HarnessSessionSummary.row` is the package's folder, in every state.
struct AgentRowByStateTests {
  private func summary(
    _ state: String?, activity: String? = nil, paceHold: PaceHold? = nil, home: String? = nil,
    package: String? = "docs/engineer.agent", cwd: String? = "src"
  ) -> HarnessSessionSummary {
    HarnessSessionSummary(
      state: state, activity: activity, cwd: cwd, home: home, package: package,
      paceHold: paceHold)
  }

  @Test func aWorkingAgentAwayFromHomeStaysAtHome() {
    #expect(summary("working").row == "docs")
  }

  @Test func aStoppingAgentStaysAtHome() {
    var stopping = summary("working")
    stopping.stop = AgentStop(state: .pending)
    #expect(stopping.row == "docs")
  }

  @Test func needsApprovalAndWaitingForYouStayAtHome() {
    #expect(summary("approval").row == "docs")
    #expect(summary("waiting").row == "docs")
  }

  @Test func anIdleAgentSitsAtItsPackagesFolder() {
    #expect(summary("idle").row == "docs")
    #expect(summary("paused").row == "docs")
  }

  @Test func limitedHeldAndStartingStayHome() {
    #expect(summary("limited").row == "docs")
    #expect(summary("idle", paceHold: .pace).row == "docs")
    #expect(summary(nil).row == "docs", "starting")
  }

  @Test func withNoPackageTheRowIsAtTheRootNotTheCwdOrHome() {
    #expect(summary("idle", package: nil).row == nil)
    #expect(summary("working", package: nil).row == nil)
    #expect(summary("working", home: "tools", package: nil, cwd: "src").row == nil)
  }

  @Test func aChangeOfCwdOrHomeMovesNoRow() {
    #expect(summary("working", cwd: nil).row == "docs")
    #expect(summary("working", cwd: "deep/er").row == "docs")
    #expect(summary("working", home: "tools", cwd: "other").row == "docs")
  }
}
