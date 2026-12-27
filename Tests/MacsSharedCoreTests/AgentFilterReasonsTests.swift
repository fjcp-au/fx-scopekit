import Testing

@testable import MacsSharedCore

/// Why an asleep agent stays under the Active filter (122247, 075520): the reasons come from
/// the rule `lists` uses, so they cannot drift from it.
struct AgentFilterReasonsTests {
  private func asleep(
    selected: Bool = false, asking: Bool = false, mail: Bool = false, reminder: Bool = false
  ) -> AgentFilter.Conversation {
    AgentFilter.Conversation(
      isRunning: false, hasMail: mail, isSelected: selected, isPaused: true, isAsking: asking,
      hasReminders: reminder)
  }

  @Test func eachReasonOnItsOwn() {
    #expect(AgentFilter.staysListedReasons(asleep(selected: true)) == [.selected])
    #expect(AgentFilter.staysListedReasons(asleep(asking: true)) == [.asking])
    #expect(AgentFilter.staysListedReasons(asleep(mail: true)) == [.hasMail])
    // a reminder alone is no reason (000130)
    #expect(AgentFilter.staysListedReasons(asleep(reminder: true)).isEmpty)
  }

  @Test func severalReasonsComeInTheOrderSelectedAskingMail() {
    #expect(
      AgentFilter.staysListedReasons(
        asleep(selected: true, asking: true, mail: true, reminder: true))
        == [.selected, .asking, .hasMail])
    #expect(AgentFilter.staysListedReasons(asleep(mail: true, reminder: true)) == [.hasMail])
  }

  @Test func aRunningShellIsAReasonAndTheRuleAgrees() {
    let row = AgentFilter.Conversation(
      isRunning: false, isPaused: true, hasReminders: true, hasRunningShell: true)
    #expect(AgentFilter.staysListedReasons(row) == [.hasRunningShell])
    let shellOnly = AgentFilter.Conversation(isRunning: false, isPaused: true, hasRunningShell: true)
    #expect(AgentFilter.staysListedReasons(shellOnly) == [.hasRunningShell])
    #expect(AgentFilter.active.lists(shellOnly))
    // the sidebar levels ignore it
    #expect(!shellOnly.staysListedAsleep)
  }

  @Test func anAsleepAgentWithNoReasonIsNotListed() {
    let none = asleep()
    #expect(AgentFilter.staysListedReasons(none).isEmpty)
    #expect(!AgentFilter.active.lists(none))
  }

  @Test func anAwakeAgentHasNoReason() {
    let awake = AgentFilter.Conversation(
      isRunning: true, hasMail: true, isSelected: true, isPaused: false, isAsking: true,
      hasReminders: true)
    #expect(AgentFilter.staysListedReasons(awake).isEmpty)
  }

  @Test func theReasonsAndTheRuleAgreeForEveryAsleepAgent() {
    let flags = [false, true]
    for running in flags { for ended in flags { for elsewhere in flags {
      for mail in flags { for selected in flags { for asking in flags { for reminder in flags {
        for red in flags {
          let row = AgentFilter.Conversation(
            isRunning: running, hasEnded: ended, isActiveElsewhere: elsewhere, hasMail: mail,
            isSelected: selected, isPaused: true, isAsking: asking, hasReminders: reminder,
            waitingOnYou: red)
          // A red agent lists with no reason: its icon already says why (082750).
          #expect(
            AgentFilter.active.lists(row) == (!AgentFilter.staysListedReasons(row).isEmpty || red),
            "\(row)")
        }
      } } }
    } } } }
  }
}
