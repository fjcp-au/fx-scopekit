import MacsSharedCore
import Testing

/// The filters nest (082750): each lists everything the next narrower one does, in the order
/// Selected, Attention, Active, All Agents, All Files.
@Suite struct AgentFilterNestingTests {
  typealias Row = AgentFilter.Conversation

  /// Every combination of an agent row's flags.
  static var everyRow: [Row] {
    var rows: [Row] = []
    for bits in 0..<(1 << 10) {
      func flag(_ index: Int) -> Bool { bits & (1 << index) != 0 }
      rows.append(
        Row(
          isRunning: flag(0), hasEnded: flag(1), isActiveElsewhere: flag(2), hasMail: flag(3),
          isSelected: flag(4), isPaused: flag(5), isAsking: flag(6), hasReminders: flag(7),
          hasRunningShell: flag(8), isIdle: flag(9)))
    }
    return rows
  }

  @Test func eachFilterListsEverythingTheNarrowerOneDoes() {
    let order = AgentFilter.allCases.sorted()
    for showsIdle in [false, true] {
      for row in Self.everyRow {
        for waitingOnYou in [false, true] {
          for starred in [false, true] {
            var row = row
            row.waitingOnYou = waitingOnYou
            row.isStarred = starred
            for (narrow, wide) in zip(order, order.dropFirst())
            where narrow.lists(row, showsIdle: showsIdle) {
              #expect(wide.lists(row, showsIdle: showsIdle), "\(narrow) in \(wide): \(row)")
            }
          }
        }
      }
    }
  }

  @Test func aChildListedByANarrowerFilterIsListedByTheWiderOnes() {
    let order = AgentFilter.allCases.sorted()
    for active in [false, true] {
      for red in [false, true] {
        for (narrow, wide) in zip(order, order.dropFirst())
        where narrow.listsChild(isActive: active, waitingOnYou: red) {
          #expect(wide.listsChild(isActive: active, waitingOnYou: red), "\(narrow) in \(wide)")
        }
      }
    }
  }

  @Test func theSharedFactTableListsTheRowsItSays() {
    for row in AgentFilter.factTable {
      for filter in AgentFilter.allCases {
        #expect(filter.lists(row.facts) == row.listedAt.contains(filter), "\(row.name): \(filter)")
      }
    }
  }

  @Test func activeListsAFailedAgentThatIsNotRunning() {
    let failed = Row(isRunning: false, waitingOnYou: true)
    #expect(AgentFilter.active.lists(failed))
    #expect(AgentFilter.active.lists(failed, showsIdle: true))
    #expect(AgentFilter.active.lists(Row(isRunning: false, isPaused: true, waitingOnYou: true)))
    #expect(AgentFilter.active.listsChild(isActive: false, waitingOnYou: true))
  }
}
