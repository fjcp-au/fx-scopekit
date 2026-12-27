import MacsSharedCore
import Testing

/// The Active filter's idle toggle (backlog items 003050 and 063925).
@Suite struct AgentFilterIdleTests {
  typealias Row = AgentFilter.Conversation

  @Test func anAwakeIdleAgentIsHiddenUnlessIdleAgentsShow() {
    let idle = Row(isRunning: true, isIdle: true)
    #expect(!AgentFilter.active.lists(idle))
    #expect(!AgentFilter.active.lists(idle, showsIdle: false))
    #expect(AgentFilter.active.lists(idle, showsIdle: true))
  }

  @Test func showingIdleListsAsleepAgentsToo() {
    let asleep = Row(isRunning: true, isPaused: true, isIdle: true)
    #expect(!AgentFilter.active.lists(asleep))
    #expect(AgentFilter.active.lists(asleep, showsIdle: true))
  }

  @Test func eachExceptionListsAnIdleAgentWhileHidden() {
    let filter = AgentFilter.active
    #expect(filter.lists(Row(isRunning: true, isSelected: true, isIdle: true)))
    #expect(filter.lists(Row(isRunning: true, isAsking: true, isIdle: true)))
    #expect(filter.lists(Row(isRunning: true, hasMail: true, isIdle: true)))
    #expect(filter.lists(Row(isRunning: false, hasRunningShell: true, isIdle: true)))
  }

  @Test func aReminderAloneDoesNotListAnIdleOrAsleepAgentWhileHidden() {
    let filter = AgentFilter.active
    #expect(!filter.lists(Row(isRunning: false, hasReminders: true, isIdle: true)))
    #expect(!filter.lists(Row(isRunning: true, isPaused: true, hasReminders: true)))
    #expect(!filter.lists(Row(isRunning: false, isPaused: true, hasReminders: true, isIdle: true)))
    // a shell beside it still lists it
    #expect(
      filter.lists(Row(isRunning: false, hasReminders: true, hasRunningShell: true, isIdle: true)))
  }

  @Test func aReminderListsAnIdleOrAsleepAgentWhenIdleAgentsAreShown() {
    let filter = AgentFilter.active
    #expect(filter.lists(Row(isRunning: false, hasReminders: true, isIdle: true), showsIdle: true))
    #expect(filter.lists(Row(isRunning: true, isPaused: true, hasReminders: true), showsIdle: true))
  }

  @Test func aWorkingAgentIsAlwaysListed() {
    for showsIdle in [false, true] {
      #expect(AgentFilter.active.lists(Row(isRunning: true), showsIdle: showsIdle))
    }
  }

  @Test func withIsIdleFalseEveryAnswerIsToday() {
    for paused in [false, true] {
      for running in [false, true] {
        let row = Row(isRunning: running, isPaused: paused)
        #expect(AgentFilter.active.lists(row) == (running && !paused))
      }
    }
  }

  @Test func otherFiltersIgnoreShowsIdle() {
    let idle = Row(isRunning: true, isIdle: true)
    #expect(AgentFilter.allFiles.lists(idle, showsIdle: false))
    #expect(!AgentFilter.selected.lists(idle, showsIdle: true))
  }

  @Test func theReasonsCoverAnyIdleAgentKeptWhileHidden() {
    let selected = Row(isRunning: true, isSelected: true, isIdle: true)
    #expect(AgentFilter.staysListedReasons(selected) == [.selected])
    #expect(AgentFilter.staysListedReasons(selected, showsIdle: true) == [])
    #expect(AgentFilter.staysListedReasons(Row(isRunning: true, isSelected: true)) == [])
    let asleep = Row(isRunning: true, isSelected: true, isPaused: true)
    #expect(AgentFilter.staysListedReasons(asleep) == [.selected], "as before")
  }

  @Test func theIdleStatesAreTheRestingGroupNotWaitingOnYou() {
    let idle: [AgentStatus] = [.idle, .asleep, .pausedByPacer, .pausedTillReset, .stopped, .stoppedHasMail]
    for status in idle { #expect(status.isIdle(), "\(status)") }
    #expect(!AgentStatus.stopped.isIdle(sessionRuns: false), "Held with no session is Off")
    for status in [
      AgentStatus.pausedForCredit, .needsApproval, .hasQuestion, .waitingOnAI,
      .starting, .compacting, .failed, .inactive, .activeElsewhere, .unknown,
    ] {
      #expect(!status.isIdle(), "\(status)")
    }
  }

  @Test func theLingerIsThirtySeconds() {
    #expect(AgentFilter.idleLinger == 30)
  }
}
