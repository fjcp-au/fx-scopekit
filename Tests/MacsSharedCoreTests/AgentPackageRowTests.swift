import Testing

@testable import MacsSharedCore

/// Where an agent's row goes under the agent packages, and the notice it carries (fx-agents-arch
/// `docs/2026-11-27-agent-packages-design.md`, fx-microprotocol `docs/agent-packages.md`).
struct AgentPackageRowTests {
  // MARK: The row by state

  @Test func theRowSitsAtThePackagesFolderAndNowhereElse() {
    #expect(WorkdirTree.place(package: "docs/a.agent") == "docs")
    #expect(WorkdirTree.place(package: "tools/x/a.agent") == "tools/x")
    #expect(WorkdirTree.place(package: "a.agent") == nil, "root package")
    #expect(WorkdirTree.place(package: nil) == nil, "no package: the root")
    #expect(WorkdirTree.place(package: "/abs/a.agent") == nil, "not in the form")
  }

  @Test func anAgentsFolderBelongsToItsParent() {
    #expect(WorkdirTree.packageOwner(of: "agents/bli-1-engineer.agent") == nil, "root's agents/")
    #expect(WorkdirTree.packageOwner(of: "fox.agent") == nil)
    #expect(WorkdirTree.packageOwner(of: "docs/fox.agent") == "docs")
    #expect(WorkdirTree.packageOwner(of: "tools/x/agents/fox.agent") == "tools/x")
    #expect(WorkdirTree.packageOwner(of: "agents/agents/fox.agent") == "agents", "one level only")
    #expect(WorkdirTree.place(package: "tools/x/agents/fox.agent") == "tools/x")
    #expect(WorkdirTree.homeForm(package: "agents/a.agent", home: nil) == ".")
    #expect(WorkdirTree.homeForm(package: "tools/x/agents/a.agent", home: nil) == "tools/x")
    #expect(WorkdirTree.packageFolder(of: "tools/x/agents/fox.agent") == "tools/x/agents")
  }

  // MARK: The package's place

  @Test func aPackagesFolderIsWhereItsRowGoes() {
    #expect(WorkdirTree.packageFolder(of: "docs/notes.md.agent") == "docs")
    #expect(WorkdirTree.packageFolder(of: "tools/x/engineer.agent") == "tools/x")
    #expect(WorkdirTree.packageFolder(of: "engineer.agent") == nil, "at the root")
  }

  @Test func aPackageNotInTheFormHasNoFolder() {
    #expect(WorkdirTree.packageFolder(of: "/abs/engineer.agent") == nil)
    #expect(WorkdirTree.packageFolder(of: "../out/engineer.agent") == nil)
    #expect(WorkdirTree.packageFolder(of: "") == nil)
    #expect(WorkdirTree.packageFolder(of: "docs/../engineer.agent") == nil, "resolved to the root")
  }

  @Test func theWorkingInWordsReadTheHomeFromThePackage() {
    #expect(WorkingIn.words(package: "docs/a.agent", home: "tools", cwd: "docs/api") == "./api/")
    #expect(WorkingIn.words(package: "docs/a.agent", home: nil, cwd: "src") == "$/src/")
    #expect(WorkingIn.words(package: "a.agent", home: nil, cwd: "src") == "./src/", "root package")
    #expect(WorkingIn.words(package: nil, home: "tools", cwd: ".") == "$/")
    #expect(WorkingIn.words(package: nil, home: "tools", cwd: "tools") == nil, "at home")
    #expect(WorkingIn.words(package: nil, home: nil, cwd: "src") == nil, "no home")
    #expect(WorkingIn.words(package: "docs/a.agent", home: nil, cwd: nil) == nil, "no cwd")
  }

  // MARK: The notice

  @Test func theFlagsGiveTheNoticeAndNoneGivesNone() {
    #expect(AgentPackageNotice(lost: true, copy: false, clash: false) == .lost)
    #expect(AgentPackageNotice(lost: false, copy: true, clash: false) == .copy)
    #expect(AgentPackageNotice(lost: false, copy: false, clash: true) == .clash)
    #expect(AgentPackageNotice(lost: false, copy: false, clash: false) == nil)
  }

  @Test func lostWinsOverCopyAndCopyOverClash() {
    #expect(AgentPackageNotice(lost: true, copy: true, clash: true) == .lost)
    #expect(AgentPackageNotice(lost: false, copy: true, clash: true) == .copy)
  }

  @Test func theNameTakesTheNoticesSuffix() {
    #expect(AgentPackageNotice.lost.displayName(of: "notes.md") == "notes.md (lost)")
    #expect(AgentPackageNotice.copy.displayName(of: "engineer") == "engineer (copy)")
    #expect(AgentPackageNotice.clash.displayName(of: "engineer") == "engineer (name clash)")
  }

  @Test func eachNoticeHasItsMessageAndItsMenu() {
    for notice in AgentPackageNotice.allCases {
      #expect(!notice.message.isEmpty)
      #expect(!notice.actions.isEmpty)
    }
    #expect(
      AgentPackageNotice.lost.actions.map(\.title)
        == ["Look Again", "Reattach to File…", "Make It a Folder Agent"])
    #expect(
      AgentPackageNotice.copy.actions.map(\.title)
        == ["Make a New Agent from This Copy", "Move to Bin"])
    #expect(AgentPackageNotice.clash.actions.map(\.title) == ["Rename…"])
  }

  @Test func everyActionHasATitle() {
    #expect(AgentPackageAction.allCases.allSatisfy { !$0.title.isEmpty })
  }
}
