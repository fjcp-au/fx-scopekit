import MacsSharedCore
import Testing

/// A starred agent is always listed (backlog 103948).
@Suite struct AgentFilterStarredTests {
  typealias Row = AgentFilter.Conversation

  @Test func aStarredIdleAgentStaysListedWhileIdleAgentsAreHidden() {
    let idle = Row(isRunning: true, isIdle: true, isStarred: true)
    #expect(AgentFilter.active.lists(idle, showsIdle: false))
    #expect(!AgentFilter.active.lists(Row(isRunning: true, isIdle: true), showsIdle: false))
  }

  @Test func aStarredAgentIsListedAtEveryFilterButSelectedInEveryState() {
    for filter in AgentFilter.allCases where filter != .selected {
      for running in [false, true] {
        for asleep in [false, true] {
          let row = Row(isRunning: running, isPaused: asleep, isStarred: true)
          #expect(filter.lists(row), "\(filter) running \(running) asleep \(asleep)")
        }
      }
    }
  }

  @Test func atSelectedOnlyTheSelectedRowListsStarredOrNot() {
    #expect(!AgentFilter.selected.lists(Row(isRunning: true, isStarred: true)))
    #expect(!AgentFilter.selected.lists(Row(isRunning: false, isPaused: true, isStarred: true)))
    #expect(AgentFilter.selected.lists(Row(isRunning: true, isSelected: true, isStarred: true)))
  }

  @Test func anUnstarredAgentIsListedAsBefore() {
    #expect(!AgentFilter.selected.lists(Row(isRunning: true)))
    #expect(!AgentFilter.attention.lists(Row(isRunning: true)))
    #expect(!AgentFilter.active.lists(Row(isRunning: false)))
  }
}
