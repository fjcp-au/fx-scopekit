import MacsSharedCore
import Testing

/// The agents filter: what each level lists, the old levels' mapping, and the stored values.
@Suite struct AgentFilterTests {
  typealias Row = AgentFilter.Conversation

  @Test func theyRunInDisplayOrder() {
    #expect(AgentFilter.allCases == [.selected, .attention, .active, .all, .allFiles])
    #expect(AgentFilter.allCases.map(\.number) == [0, 1, 2, 3, 4])
    #expect(
      AgentFilter.allCases.map(\.title)
        == ["Selected", "Attention", "Active", "All Agents", "All Files"])
    #expect(AgentFilter.allCases.sorted() == AgentFilter.allCases)
    #expect(AgentFilter.standard == .allFiles)
  }

  @Test func everyLevelIsSavedAndReadBack() {
    for filter in AgentFilter.allCases { #expect(AgentFilter(saved: filter.rawValue) == filter) }
    #expect(AgentFilter.all.rawValue == "allAgents")
    #expect(AgentFilter(saved: "allAgents") == .all)
  }

  @Test func savedValuesFallBackToAllFiles() {
    #expect(AgentFilter(saved: "selected") == .selected)
    #expect(AgentFilter(saved: "active") == .active)
    #expect(AgentFilter(saved: "all") == .allFiles)
    #expect(AgentFilter(saved: "allFiles") == .allFiles)
    #expect(AgentFilter(saved: nil) == .allFiles)
    #expect(AgentFilter(saved: "sessions") == .active)
    #expect(AgentFilter(saved: "selected") == .selected)
    #expect(AgentFilter(saved: "files") == .allFiles)
    #expect(AgentFilter(saved: "nonsense") == .allFiles)
  }

  @Test func theOldLevelsMap() {
    #expect(AgentFilter(mode: .selected) == .selected)
    #expect(AgentFilter(mode: .sessions) == .active)
    #expect(AgentFilter(mode: .agents) == .allFiles)
    #expect(AgentFilter(mode: .microspaces) == .allFiles)
    #expect(AgentFilter(mode: .conversations) == .allFiles)
  }

  @Test func selectedListsOnlyTheSelectedRow() {
    let filter = AgentFilter.selected
    #expect(filter.lists(Row(isRunning: false, isSelected: true)))
    #expect(filter.lists(Row(isRunning: true, isSelected: true, isPaused: true)))
    #expect(!filter.lists(Row(isRunning: true)))
    #expect(!filter.lists(Row(isRunning: false, hasMail: true)))
    #expect(!filter.listsChild(isActive: true))
    #expect(!filter.listsContainer(holdingListed: false, holdingMicrospace: true, isMicrospace: true))
    #expect(filter.listsContainer(holdingListed: true, holdingMicrospace: false, isMicrospace: false))
  }

  @Test func activeListsAnAgentWithAReminderUnlessItIsAsleepAndIdleAgentsAreHidden() {
    let filter = AgentFilter.active
    #expect(filter.lists(Row(isRunning: false, hasReminders: true)))
    #expect(!filter.lists(Row(isRunning: true, isPaused: true, hasReminders: true)))
    #expect(filter.lists(Row(isRunning: true, isPaused: true, hasReminders: true), showsIdle: true))
    #expect(!filter.lists(Row(isRunning: false)))
    #expect(!AgentFilter.selected.lists(Row(isRunning: false, hasReminders: true)))
    // so its microspace lists as one holding a listed agent
    #expect(
      filter.listsContainer(
        holdingListed: filter.lists(Row(isRunning: false, hasReminders: true)),
        holdingMicrospace: false, isMicrospace: true))
  }

  @Test func activeListsAnAgentWithARunningShellAsleepOrNot() {
    let filter = AgentFilter.active
    #expect(filter.lists(Row(isRunning: false, hasRunningShell: true)))
    #expect(filter.lists(Row(isRunning: true, isPaused: true, hasRunningShell: true)))
    #expect(!filter.lists(Row(isRunning: false, isPaused: true)))
    #expect(!AgentFilter.selected.lists(Row(isRunning: false, hasRunningShell: true)))
  }

  @Test func activeListsTheKeptAndAskingAndNotTheAsleep() {
    let filter = AgentFilter.active
    #expect(filter.lists(Row(isRunning: true)))
    #expect(filter.lists(Row(isRunning: false, hasEnded: true)))
    #expect(filter.lists(Row(isRunning: false, isActiveElsewhere: true)))
    #expect(filter.lists(Row(isRunning: false, hasMail: true)))
    #expect(filter.lists(Row(isRunning: false, isAsking: true)))
    #expect(!filter.lists(Row(isRunning: false)))
    #expect(!filter.lists(Row(isRunning: true, isPaused: true)))
    // an asleep one still shows when selected, with mail or asking
    #expect(filter.lists(Row(isRunning: true, isSelected: true, isPaused: true)))
    #expect(filter.lists(Row(isRunning: true, hasMail: true, isPaused: true)))
    #expect(filter.lists(Row(isRunning: true, isPaused: true, isAsking: true)))
    #expect(filter.listsChild(isActive: true))
    #expect(!filter.listsChild(isActive: false))
  }

  @Test func activeListsAContainerOnlyForAListedAgentOrASchedule() {
    let filter = AgentFilter.active
    #expect(!filter.listsContainer(holdingListed: false, holdingMicrospace: true, isMicrospace: true))
    #expect(filter.listsContainer(holdingListed: true, holdingMicrospace: false, isMicrospace: false))
    #expect(
      filter.listsContainer(
        holdingListed: false, holdingMicrospace: false, isMicrospace: true, hasSchedule: true))
  }

  @Test func allListsEveryAgentAsleepOnesToo() {
    let filter = AgentFilter.all
    for row in [
      Row(isRunning: false), Row(isRunning: true, isPaused: true),
      Row(isRunning: false, isPaused: true), Row(isRunning: true),
    ] {
      #expect(filter.lists(row), "\(row)")
    }
    #expect(filter.listsChild(isActive: false))
    #expect(filter.listsContainer(holdingListed: false, holdingMicrospace: false, isMicrospace: true))
    #expect(filter.listsContainer(holdingListed: false, holdingMicrospace: true, isMicrospace: false))
    #expect(filter.listsContainer(holdingListed: true, holdingMicrospace: false, isMicrospace: false))
    #expect(
      !filter.listsContainer(holdingListed: false, holdingMicrospace: false, isMicrospace: false))
  }

  @Test func filesListOnlyAtAllFilesAndWhenSelected() {
    for filter in [AgentFilter.selected, .active, .all] {
      #expect(!filter.listsFile(), "\(filter)")
      #expect(!filter.listsFile(showsHidden: true), "\(filter)")
      #expect(filter.listsFile(isSelected: true), "\(filter)")
    }
    let filter = AgentFilter.allFiles
    #expect(filter.listsFile())
    #expect(!filter.listsFile(isHidden: true))
    #expect(filter.listsFile(isHidden: true, showsHidden: true))
    #expect(filter.lists(Row(isRunning: false)))
    #expect(filter.listsChild(isActive: false))
  }

  @Test func allFilesListsAFolderHoldingAFile() {
    // below All Files only a selected file lists, and its folders list with it
    for filter in AgentFilter.allCases {
      #expect(
        filter.listsContainer(
          holdingListed: false, holdingMicrospace: false, isMicrospace: false,
          holdingListedFile: true), "\(filter)")
      #expect(
        !filter.listsContainer(
          holdingListed: false, holdingMicrospace: false, isMicrospace: false), "\(filter)")
    }
  }

  @Test func aSelectedFileInAHiddenFolderKeepsItsFolderAtEveryLevel() {
    for filter in AgentFilter.allCases {
      #expect(
        filter.listsContainer(
          holdingListed: false, holdingMicrospace: false, isMicrospace: false,
          holdingListedFile: true, isHidden: true), "\(filter)")
    }
  }

  @Test func aHiddenFolderHoldingAnAgentListsAtEveryLevelWhateverTheToggle() {
    for filter in AgentFilter.allCases {
      for shows in [false, true] {
        #expect(
          filter.listsContainer(
            holdingListed: true, holdingMicrospace: false, isMicrospace: false, isHidden: true,
            showsHidden: shows), "\(filter) \(shows)")
      }
    }
  }

  @Test func aHiddenMicrospaceHoldingNothingListedListsOnlyAtAllFilesWithTheToggle() {
    for filter in AgentFilter.allCases {
      for shows in [false, true] {
        let listed = filter.listsContainer(
          holdingListed: false, holdingMicrospace: false, isMicrospace: true,
          isHidden: true, showsHidden: shows)
        #expect(listed == (filter == .allFiles && shows), "\(filter) \(shows)")
      }
    }
  }

  /// Under the levels it replaces, the same agents show, bar the asleep ones under Inactive
  /// and Files, which All lists.
  @Test func theMappedLevelsListWhatTheOldOnesDid() {
    let rows = [
      Row(isRunning: true), Row(isRunning: false, hasMail: true), Row(isRunning: false),
      Row(isRunning: true, isSelected: true, isPaused: true), Row(isRunning: false, isAsking: true),
    ]
    for mode in [SidebarViewMode.selected, .sessions] {
      let filter = AgentFilter(mode: mode)
      for row in rows { #expect(filter.lists(row) == mode.lists(row), "\(mode) \(row)") }
      for active in [false, true] {
        #expect(filter.listsChild(isActive: active) == mode.listsChild(isActive: active), "\(mode)")
      }
      for listed in [false, true] {
        for schedule in [false, true] {
          #expect(
            filter.listsContainer(
              holdingListed: listed, holdingMicrospace: false, isMicrospace: false,
              hasSchedule: schedule)
              == mode.listsContainer(
                holdingListed: listed, holdingMicrospace: false, isMicrospace: false,
                hasSchedule: schedule),
            "\(mode)")
        }
      }
    }
    for row in rows {
      #expect(AgentFilter.allFiles.lists(row) == SidebarViewMode.conversations.lists(row))
    }
  }
}
