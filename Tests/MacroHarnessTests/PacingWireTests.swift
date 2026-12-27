import Foundation
import MacsSharedCore
import Testing

@testable import MacroHarness

/// The pacer on the harness wire (fx-microprotocol 6.16.0, `docs/pacing.md`): the `pacing` event,
/// the summary's `held`, and a client's `pacing-set`, against mitp's fixture
/// `docs/fixtures/pacing.jsonl` (copied as `Fixtures/pacing.jsonl`, kept equal to it by
/// `AuditFixtureDriftTests`).
struct PacingWireTests {
  /// The `wire` of each fixture line whose `link` is `link`, in order, as the file's JSON.
  private func wires(_ link: String) throws -> [[String: Any]] {
    let url = try #require(
      Bundle.module.url(forResource: "pacing", withExtension: "jsonl", subdirectory: "Fixtures"))
    let text = try String(contentsOf: url, encoding: .utf8)
    return try text.split(separator: "\n").compactMap { line in
      let object = try JSONSerialization.jsonObject(with: Data(line.utf8))
      let row = try #require(object as? [String: Any])
      guard row["link"] as? String == link else { return nil }
      return row["wire"] as? [String: Any]
    }
  }

  /// The fixture's states as the harness sends them: each with its `type`.
  private func states() throws -> [Pacing] {
    try wires("state").map { wire in
      var wire = wire
      wire["type"] = "pacing"
      let line = String(decoding: try JSONSerialization.data(withJSONObject: wire), as: UTF8.self)
      guard case .pacing(let pacing)? = HarnessMessage(line: line) else {
        Issue.record("not a pacing message: \(line)")
        return Pacing()
      }
      return pacing
    }
  }

  private func at(_ seconds: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(seconds)) }

  // MARK: The pacing event

  @Test func theOnCourseStateDecodesWhole() throws {
    let pacing = try #require(states().first)
    #expect(pacing.policy == .finish)
    #expect(pacing.override == nil)
    #expect(pacing.speed == .onCourse)
    #expect(pacing.slots == 4)
    #expect(pacing.inUse == 3)
    #expect(pacing.reason == .window)
    #expect(pacing.limitingWindow == "five_hour")
    #expect(pacing.observedAt == at(1_796_072_400))
    #expect(pacing.showsLine)
    #expect(
      pacing.windows == [
        PaceWindow(
          name: "five_hour", target: 0.9, projected: 0.87, resetsAt: at(1_796_083_200), slots: 4),
        PaceWindow(
          name: "seven_day", target: 0.9, projected: 0.61, resetsAt: at(1_796_515_200), slots: 7),
      ])
    #expect(pacing.limiting?.name == "five_hour")
    #expect(pacing.window(named: "seven_day")?.slots == 7)
  }

  @Test func anOverrideKeepsItsPolicyEndAndWho() throws {
    let pacing = try states()[1]
    #expect(pacing.policy == .finish, "the policy chosen stays under the override")
    #expect(
      pacing.override
        == PaceOverride(policy: .maximum, until: at(1_796_083_200), by: "felix"))
    #expect(pacing.speed == .maximum)
    #expect(pacing.reason == .override)
    #expect(pacing.limitingWindow == nil)
    #expect(pacing.windows.count == 1)
    #expect(pacing.windows[0].projected == nil, "no trusted rate: no projection")
    #expect(pacing.windows[0].slots == nil)
  }

  @Test func theStoppedStateHasNoSlotsAndItsReason() throws {
    let pacing = try states()[2]
    #expect(pacing.speed == .stopped)
    #expect(pacing.slots == 0)
    #expect(pacing.inUse == 2, "turns that began before the stop go on")
    #expect(pacing.reason == .reserve)
  }

  @Test func theOtherStatesDecode() throws {
    let all = try states()
    #expect(all.count == 9)
    #expect(all[3].speed == .economy)
    #expect(all[3].policy == .economy)
    #expect(all[3].windows.isEmpty, "no figures: no windows")
    #expect(all[4].speed == .slowing)
    #expect(all[4].reason == .learning)
    #expect(all[5].policy == .off)
    #expect(all[5].reason == .policy)
    #expect(all[6].reason == .api)
    #expect(all.allSatisfy { $0.showsLine })
  }

  // MARK: The pacer's own figures (mitp 6.21.0)

  @Test func theFullStateCarriesTheSlotsReserveAndCreditFigures() throws {
    let pacing = try states()[7]
    #expect(pacing.maxSlots == 8)
    #expect(pacing.apiSlots == 3)
    #expect(pacing.wanting == 3)
    #expect(pacing.reserve == 0.1)
    #expect(pacing.creditPerDay == 5.0)
    #expect(pacing.spentToday == 1.25)
    #expect(pacing.windows.map(\.reason) == [.window, .reserve])
  }

  @Test func aWindowRejectedAsAWholeIsARowOfNameAndReason() throws {
    let pacing = try states()[8]
    #expect(pacing.speed == .stopped)
    #expect(pacing.wanting == 0)
    #expect(pacing.spentToday == 5.0)
    #expect(pacing.apiSlots == nil)
    #expect(pacing.windows == [PaceWindow(name: "five_hour", reason: .credit)])
  }

  @Test func theOlderStatesCarryNoneOfThem() throws {
    for pacing in try states().prefix(7) {
      #expect(pacing.maxSlots == nil && pacing.apiSlots == nil && pacing.wanting == nil)
      #expect(pacing.reserve == nil && pacing.creditPerDay == nil && pacing.spentToday == nil)
      #expect(pacing.windows.allSatisfy { $0.reason == nil })
    }
  }

  @Test func aWindowReasonOutsideTheFourIsNoReason() throws {
    let line = """
      {"type":"pacing","windows":[{"name":"a","reason":"policy"},{"name":"b","reason":"override"},\
      {"name":"c","reason":"api"},{"name":"d","reason":"moon"},{"name":"e","reason":"learning"},\
      {"name":"f","reason":7}]}
      """
    guard case .pacing(let pacing)? = HarnessMessage(line: line) else {
      Issue.record("not pacing")
      return
    }
    #expect(pacing.windows.map(\.reason) == [nil, nil, nil, nil, .learning, nil])
  }

  @Test func aBadFigureIsAbsent() throws {
    let line = """
      {"type":"pacing","max_slots":"8","api_slots":2.5,"wanting":-3,"reserve":1.5,\
      "credit_per_day":-1,"spent_today":"5"}
      """
    guard case .pacing(let pacing)? = HarnessMessage(line: line) else {
      Issue.record("not pacing")
      return
    }
    #expect(pacing.maxSlots == nil)
    #expect(pacing.apiSlots == nil, "a fraction is no count")
    #expect(pacing.wanting == 0, "a count is never negative")
    #expect(pacing.reserve == nil, "a share is 0 to 1")
    #expect(pacing.creditPerDay == nil)
    #expect(pacing.spentToday == nil)
  }

  @Test func aPacingMessageIsAtTheTopLevelAndHasNoReq() throws {
    let message = try #require(HarnessMessage(line: #"{"type":"pacing","speed":"on-course"}"#))
    #expect(message.session == nil)
    #expect(message.req == nil)
  }

  /// An older harness sends none of it; a partial event from a newer one may send a part. Every
  /// default reads as "no pacing": never "Stopped" from a missing speed.
  @Test func anEmptyOrPartialEventShowsNoLine() throws {
    let empty = try #require(HarnessMessage(line: #"{"type":"pacing"}"#))
    #expect(empty == .pacing(Pacing()))
    guard case .pacing(let pacing) = empty else { return }
    #expect(pacing.speed == nil)
    #expect(pacing.slots == 0)
    #expect(pacing.inUse == nil)
    #expect(!pacing.showsLine)
    #expect(pacing.windows.isEmpty)

    let slotsOnly = try #require(HarnessMessage(line: #"{"type":"pacing","slots":0}"#))
    guard case .pacing(let zero) = slotsOnly else { return }
    #expect(zero.slots == 0)
    #expect(!zero.showsLine, "0 slots with no speed is not Stopped")
  }

  @Test func anUnknownNameReadsAsOtherAndKeepsItsWord() throws {
    let line = """
      {"type":"pacing","policy":"turbo","speed":"warp","reason":"moon","slots":2,\
      "override":{"policy":"hyper","by":"x"},"extra":1,\
      "windows":[{"name":"seven_day_cosmic","target":0.9},{"target":0.5},"x",{"name":""}]}
      """
    guard case .pacing(let pacing)? = HarnessMessage(line: line) else {
      Issue.record("not pacing")
      return
    }
    #expect(pacing.policy == .other("turbo"))
    #expect(pacing.policy?.choice == nil, "never a policy a client may ask for")
    #expect(pacing.speed == .other("warp"))
    #expect(!pacing.showsLine, "a speed this build doesn't know shows no line")
    #expect(pacing.reason == .other("moon"))
    #expect(pacing.override == PaceOverride(policy: .other("hyper"), until: nil, by: "x"))
    #expect(pacing.windows.map(\.name) == ["seven_day_cosmic"], "a window with no name is skipped")
  }

  @Test func aFieldOfTheWrongTypeIsAbsent() throws {
    let line = """
      {"type":"pacing","policy":7,"speed":true,"slots":"3","in_use":2.5,"observed_at":"now",\
      "override":"maximum","windows":"none"}
      """
    guard case .pacing(let pacing)? = HarnessMessage(line: line) else {
      Issue.record("not pacing")
      return
    }
    #expect(pacing == Pacing())
  }

  // MARK: The summary's held

  @Test func theSummaryHoldsAnIdleAgentForAPaceSlot() throws {
    let wire = try #require(wires("summary").first)
    let summary = HarnessSessionSummary(object: wire)
    #expect(summary.paceHold == .pace)
    #expect(summary.starter == "felix")
    #expect(summary.held == nil, "the mover's count is a number: a string is no count")
    #expect(summary.paceHold?.words == "Waiting for a slot")
  }

  @Test func theMoversCountIsNotAHold() {
    let summary = HarnessSessionSummary(object: ["held": 3])
    #expect(summary.held == 3)
    #expect(summary.paceHold == nil)
  }

  @Test func anUnknownHoldIsKeptAndShownAsHeld() {
    let summary = HarnessSessionSummary(object: ["state": "idle", "held": "quota"])
    #expect(summary.paceHold == .other("quota"))
    #expect(summary.paceHold?.words == "Held")
    #expect(HarnessSessionSummary(object: ["held": ""]).paceHold == nil)
    #expect(HarnessSessionSummary(object: [:]).paceHold == nil, "an older harness sends none")
  }

  // MARK: pacing-set

  @Test func theClientsSetsAreTheFixturesFiveForms() throws {
    let changes: [PacingChange] = [
      .policy(.economy), .override(.maximum, for: .oneHour),
      .override(.finish, for: .thirtyMinutes), .override(.off), .back,
    ]
    let sets = try wires("set")
    #expect(sets.count == changes.count)
    for (change, wire) in zip(changes, sets) {
      let line = HarnessRequest.pacingSet(change).wireLine(req: nil)
      let sent = try #require(
        JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
      #expect(NSDictionary(dictionary: sent) == NSDictionary(dictionary: wire), "\(line)")
    }
  }

  @Test func anOverrideWritesItsLengthWhole() throws {
    let line = HarnessRequest.pacingSet(.override(.off)).wireLine(req: "c7")
    #expect(line == #"{"for":"reset","override":"off","req":"c7","type":"pacing-set"}"#)
    #expect(HarnessRequest.pacingSet(.back).wireLine(req: nil) == #"{"back":true,"type":"pacing-set"}"#)
    #expect(HarnessRequest.pacingSet(.back).session == nil)
  }

  @Test func everyFormTheClientCanBuildIsOneTheHarnessAccepts() {
    var changes: [PacingChange] = [.back]
    for choice in PaceChoice.allCases {
      changes.append(.policy(choice))
      for length in PaceLength.allCases { changes.append(.override(choice, for: length)) }
    }
    for change in changes {
      let object = change.object
      let forms = ["policy", "override", "back"].filter { object[$0] != nil }
      #expect(forms.count == 1, "exactly one form: \(object)")
      #expect(object["for"] == nil || object["override"] != nil, "for only with an override")
      #expect(object["back"] as? Bool != false)
    }
  }
}
