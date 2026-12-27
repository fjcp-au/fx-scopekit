import Foundation
import Testing

@testable import MacsSharedCore

/// The pacing types and the Pace menu: pure, no harness.
struct PacingTests {
  private func pacing(_ json: String) throws -> Pacing {
    let object = try JSONSerialization.jsonObject(with: Data(json.utf8))
    return Pacing(object: try #require(object as? [String: Any]))
  }

  @Test func anEmptyEventReadsAsNoPacing() throws {
    let empty = try pacing("{}")
    #expect(empty.policy == nil)
    #expect(empty.speed == nil)
    #expect(empty.slots == 0)
    #expect(empty.windows.isEmpty)
    #expect(!empty.showsLine, "a missing speed is not Stopped")
    #expect(!(try pacing(#"{"speed":"warp","slots":2}"#)).showsLine)
    #expect(try pacing(#"{"speed":"stopped"}"#).showsLine)
  }

  @Test func newNamesKeepTheirWire() throws {
    let state = try pacing(
      """
      {"policy":"turbo","speed":"warp","reason":"mood","slots":2,\
      "override":{"policy":"hyper","by":"x"}}
      """)
    #expect(state.policy == .other("turbo"))
    #expect(state.policy?.wire == "turbo")
    #expect(state.speed == .other("warp"))
    #expect(state.speed?.wire == "warp")
    #expect(state.reason == .other("mood"))
    #expect(state.override?.policy == .other("hyper"))
    #expect(PacePolicy.other("turbo").choice == nil)
    #expect(PacePolicy.maximum.choice == .maximum)
  }

  @Test func badFieldsAreAbsentAndWindowsWithoutNamesSkipped() throws {
    let state = try pacing(
      """
      {"policy":3,"slots":-2,"in_use":"x","windows":[{"target":0.9},\
      {"name":"five_hour","target":"high","slots":-1,"resets_at":1796083200},"junk"]}
      """)
    #expect(state.policy == nil)
    #expect(state.slots == 0)
    #expect(state.inUse == nil)
    #expect(state.windows.count == 1)
    #expect(state.windows[0].target == nil)
    #expect(state.windows[0].slots == 0)
    #expect(state.windows[0].resetsAt == Date(timeIntervalSince1970: 1_796_083_200))
  }

  @Test func theLimitingWindowIsFoundByName() throws {
    let state = try pacing(
      """
      {"speed":"on-course","limiting_window":"seven_day","windows":[{"name":"five_hour"},\
      {"name":"seven_day","target":0.8}]}
      """)
    #expect(state.limiting?.target == 0.8)
    #expect(state.window(named: "five_hour")?.name == "five_hour")
    #expect(try pacing(#"{"limiting_window":"x"}"#).limiting == nil)
  }

  @Test func eachChangeIsOneOfTheThreeRequests() {
    #expect(PacingChange.policy(.finish).object as NSDictionary == ["policy": "finish"])
    #expect(
      PacingChange.override(.maximum, for: .oneHour).object as NSDictionary
        == ["override": "maximum", "for": "1h"])
    #expect(
      PacingChange.override(.economy).object as NSDictionary
        == ["override": "economy", "for": "reset"])
    #expect(PacingChange.back.object as NSDictionary == ["back": true])
    #expect(PaceLength.allCases.map(\.rawValue) == ["30m", "1h", "reset"])
  }

  @Test func theMenuWithoutAStateMarksNothing() {
    for menu in [PaceMenu(), PaceMenu(Pacing())] {
      #expect(menu.policies.map(\.title) == ["Finish the Window", "Economy", "Maximum", "Off"])
      #expect(menu.policies.allSatisfy { !$0.isCurrent })
      #expect(menu.overrides.allSatisfy { !$0.isCurrent })
      #expect(menu.back == nil)
      #expect(menu.policies.map(\.change) == PaceChoice.allCases.map { .policy($0) })
    }
  }

  @Test func theMenuMarksThePolicyAndTheOverride() {
    let steady = PaceMenu(Pacing(policy: .economy))
    #expect(steady.policies.filter(\.isCurrent).map(\.title) == ["Economy"])
    #expect(steady.back == nil)

    let held = PaceMenu(
      Pacing(policy: .finish, override: PaceOverride(policy: .maximum, by: "felix")))
    #expect(held.policies.filter(\.isCurrent).map(\.title) == ["Finish the Window"])
    #expect(held.overrides.filter(\.isCurrent).map(\.title) == ["Maximum"])
    #expect(held.overrides.flatMap(\.items).allSatisfy { !$0.isCurrent }, "the group carries the mark")
    #expect(held.back?.title == "Back to Policy")
    #expect(held.back?.change == .back)
  }

  @Test func eachOverrideGroupOffersTheThreeLengths() throws {
    let menu = PaceMenu()
    #expect(menu.overrides.map(\.title) == ["Finish the Window", "Economy", "Maximum", "Off"])
    let maximum = try #require(menu.overrides.first { $0.choice == .maximum })
    #expect(maximum.items.map(\.title) == ["30 Minutes", "1 Hour", "Until the 5-Hour Reset"])
    #expect(
      maximum.items.map(\.change)
        == [
          .override(.maximum, for: .thirtyMinutes), .override(.maximum, for: .oneHour),
          .override(.maximum, for: .untilReset),
        ])
    #expect(PaceMenu.overrideTitle == "Override")
  }

  @Test func holdWords() {
    #expect(PaceHold(wire: "pace") == .pace)
    #expect(PaceHold.pace.words == "Waiting for a slot")
    #expect(PaceHold(wire: "later").words == "Held")
  }
}
