import MacsSharedCore
import Testing

/// The Attention filter (083816): only the agents whose icon is red, and the selected row.
@Suite struct AgentFilterAttentionTests {
  typealias Row = AgentFilter.Conversation

  @Test func itListsARedAgentWhateverElseIsTrue() {
    let filter = AgentFilter.attention
    #expect(filter.lists(Row(isRunning: false, waitingOnYou: true)))
    #expect(filter.lists(Row(isRunning: true, isPaused: true, waitingOnYou: true)))
    #expect(filter.lists(Row(isRunning: true, isIdle: true, waitingOnYou: true)))
  }

  @Test func itHidesEveryAgentThatIsNotRed() {
    let filter = AgentFilter.attention
    for row in [
      Row(isRunning: true), Row(isRunning: false), Row(isRunning: false, hasMail: true),
      Row(isRunning: false, hasEnded: true), Row(isRunning: true, isPaused: true),
      Row(isRunning: false, isAsking: true), Row(isRunning: false, hasReminders: true),
      Row(isRunning: false, hasRunningShell: true),
    ] {
      #expect(!filter.lists(row), "\(row)")
    }
  }

  @Test func theSelectedRowStaysListed() {
    #expect(AgentFilter.attention.lists(Row(isRunning: false, isSelected: true)))
  }

  @Test func everyRedStatusListsAndEveryOtherHides() {
    for state in AgentStatus.allCases {
      let row = Row(isRunning: true, waitingOnYou: state.waitingOnYou)
      #expect(AgentFilter.attention.lists(row) == state.waitingOnYou, "\(state)")
    }
  }

  @Test func aChildListsOnlyWhenRed() {
    let filter = AgentFilter.attention
    #expect(filter.listsChild(isActive: false, waitingOnYou: true))
    #expect(filter.listsChild(isActive: true, waitingOnYou: true))
    #expect(!filter.listsChild(isActive: true))
    #expect(!filter.listsChild(isActive: false, waitingOnYou: false))
  }

  @Test func otherFiltersIgnoreTheRedChild() {
    for filter in AgentFilter.allCases where filter != .attention && filter != .active {
      #expect(
        filter.listsChild(isActive: true, waitingOnYou: false)
          == filter.listsChild(isActive: true, waitingOnYou: true), "\(filter)")
    }
  }

  @Test func noFileListsExceptASelectedOne() {
    let filter = AgentFilter.attention
    #expect(!filter.listsFile())
    #expect(!filter.listsFile(showsHidden: true))
    #expect(filter.listsFile(isSelected: true))
  }

  @Test func aContainerListsOnlyForWhatItHolds() {
    let filter = AgentFilter.attention
    #expect(!filter.listsContainer(holdingListed: false, holdingMicrospace: true, isMicrospace: true))
    #expect(
      !filter.listsContainer(
        holdingListed: false, holdingMicrospace: false, isMicrospace: true, hasSchedule: true))
    #expect(filter.listsContainer(holdingListed: true, holdingMicrospace: false, isMicrospace: false))
  }

  @Test func itIsSavedAndReadBack() {
    #expect(AgentFilter.attention.rawValue == "attention")
    #expect(AgentFilter(saved: "attention") == .attention)
    #expect(AgentFilter.attention.number == 1)
    #expect(AgentFilter.attention.title == "Attention")
    #expect(AgentFilter.attention.accessibilityValue == "Agents that need you")
  }
}
