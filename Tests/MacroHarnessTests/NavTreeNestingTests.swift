import Foundation
import MacsSharedCore
import Testing

@testable import MacroHarness

/// The filters nest over the whole tree, and a conversation with no session reads the same
/// in both apps (082750).
struct NavTreeNestingTests {
  private func store() throws -> NavTreeStore {
    var store = NavTreeStore()
    store.apply(try #require(NavTreeMessage(line: NavTreeTests.rootLine)))
    store.apply(try #require(NavTreeMessage(line: NavTreeTests.notesLine)))
    return store
  }

  private func conversation(_ extra: [String: Any]) throws -> HarnessConversation {
    var object: [String: Any] = [
      "location": "/work/arch", "id": "2026-11-27-110500+0800",
      "stamp": "2026-11-27-110500+0800", "short": "11:05", "active_elsewhere": false,
    ]
    object.merge(extra) { $1 }
    return try #require(HarnessConversation(object: object))
  }

  @Test func theListedKeysNestFromSelectedToAllFiles() throws {
    let engineer = "2026-12-03-090000+1100-engineer"
    let order = AgentFilter.allCases.sorted()
    for red in [false, true] {
      for running in [false, true] {
        for starred in [false, true] {
          for selected in [false, true] {
            let facts = NavFacts(
              agent: { node in
                AgentFilter.Conversation(
                  isRunning: running && node.id == engineer,
                  isSelected: selected && node.id == engineer,
                  waitingOnYou: red && node.id == engineer,
                  isStarred: starred && node.id != engineer)
              },
              isActive: { $0.shell == "build" }, isSelected: { selected && $0.id == engineer },
              isWaitingOnYou: { red && $0.shell == "build" })
            for showsIdle in [false, true] {
              let keys = try order.map {
                try store().listedKeys($0, facts: facts, showsIdle: showsIdle)
              }
              for (narrow, wide) in zip(keys, keys.dropFirst()) {
                #expect(narrow.isSubset(of: wide), "\(narrow.subtracting(wide))")
              }
            }
          }
        }
      }
    }
  }

  @Test func aFailedAgentWithNoSessionIsRedAndListedAtActive() throws {
    let failed = try conversation(["status": "failed"])
    let facts = NavFacts.inactive(failed, selected: false, hasReminders: false)
    #expect(facts.waitingOnYou)
    #expect(!facts.isRunning)
    #expect(AgentFilter.active.lists(facts))
    #expect(AgentFilter.attention.lists(facts))
  }

  @Test func inactiveStateReadsTheStatusThenElsewhereThenAStop() throws {
    #expect(NavFacts.inactiveState(try conversation([:])) == .inactive)
    #expect(NavFacts.inactiveState(try conversation(["status": "failed"])) == .failed)
    #expect(
      NavFacts.inactiveState(try conversation(["active_elsewhere": true])) == .activeElsewhere)
  }

  @Test func aStopWithMailIsHeldWithMailNotRedAndListedAtActive() throws {
    let held = try conversation(["stop": ["state": "stopped"], "mail": 1])
    #expect(NavFacts.inactiveState(held) == .stoppedHasMail)
    let facts = NavFacts.inactive(held, selected: false, hasReminders: false)
    #expect(!facts.waitingOnYou && facts.hasMail)
    #expect(AgentFilter.active.lists(facts) && !AgentFilter.attention.lists(facts))
  }

  @Test func aStopWithNoMailIsHeldAndNotRed() throws {
    let held = try conversation(["stop": ["state": "stopped"]])
    #expect(NavFacts.inactiveState(held) == .stopped)
    #expect(!NavFacts.inactive(held, selected: false, hasReminders: false).waitingOnYou)
  }

  @Test func aPendingStopCountsAsAStop() throws {
    let held = try conversation(["stop": ["state": "pending"], "mail": 3])
    #expect(NavFacts.inactiveState(held) == .stoppedHasMail)
    #expect(NavFacts.inactiveState(try conversation(["stop": ["state": "pending"]])) == .stopped)
    #expect(NavFacts.inactiveState(try conversation(["stop": ["state": "later"]])) == .inactive)
  }

  @Test func theSharedFactTableListsTheSameRowsThroughTheTree() throws {
    let engineer = "2026-12-03-090000+1100-engineer"
    for row in AgentFilter.factTable {
      let facts = NavFacts(agent: { $0.id == engineer ? row.facts : .init(isRunning: false) })
      for filter in AgentFilter.allCases {
        let keys = try store().listedKeys(filter, facts: facts)
        #expect(keys.contains("agent:" + engineer) == row.listedAt.contains(filter),
          "\(row.name): \(filter)")
      }
    }
  }

  @Test func mailAndStarCarryIntoTheInactiveFacts() throws {
    let facts = NavFacts.inactive(
      try conversation(["mail": 2, "starred": true]), selected: true, hasReminders: true)
    #expect(facts.hasMail && facts.isStarred && facts.isSelected && facts.hasReminders)
  }
}
