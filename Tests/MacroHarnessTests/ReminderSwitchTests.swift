import Foundation
import MacsSharedCore
import Testing

@testable import MacroHarness

/// A reminder's off switch (140744; fx-microprotocol 8.35.0, `docs/scheduled-prompts.md`).
struct ReminderSwitchTests {
  private static let helloWith =
    #"{"type":"hello","protocol":1,"version":"1.141.0","kinds":["agent"],"root":"/r","client":1,"features":["reminders","reminder-switch"]}"#
  private static let helloWithout =
    #"{"type":"hello","protocol":1,"version":"1.140.0","kinds":["agent"],"root":"/r","client":1,"features":["reminders"]}"#

  private func client(hello: String?, written: ReminderCancelTests.Written = .init())
    -> HarnessClient
  {
    let transport = DecideTests.Answering { _ in
      written.increment()
      return .failed("no reply")
    }
    let client = HarnessClient(transport: transport, deliver: { _ in })
    if let hello { client.receive(line: hello) }
    return client
  }

  private func prompt(_ json: String) throws -> ScheduledPrompt {
    let object = try #require(
      try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    return try #require(ScheduledPrompt(object: object))
  }

  @Test func theRequestIsWrittenAsTheDocsShowIt() throws {
    let enable = HarnessRequest.reminderEnable(
      microspace: "/m", stamp: "2026-12-03-101010+0800", id: "20261202090000-k3f9", enabled: false)
    let data = Data(enable.wireLine(req: "r1").utf8)
    let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(object["type"] as? String == "reminder-enable")
    #expect(object["microspace"] as? String == "/m")
    #expect(object["stamp"] as? String == "2026-12-03-101010+0800")
    #expect(object["id"] as? String == "20261202090000-k3f9")
    #expect(object["enabled"] as? Bool == false, "a real false, not 0")
    #expect(enable.session == nil, "about an agent by stamp, not a session")
  }

  @Test func theFeatureOffersTheSwitch() {
    #expect(HarnessFeature.reminderSwitch == "reminder-switch")
    #expect(client(hello: Self.helloWith).canSwitchReminders)
    #expect(!client(hello: Self.helloWithout).canSwitchReminders, "an older maha")
    #expect(!client(hello: nil).canSwitchReminders, "before the hello")
  }

  @Test func switchingSendsOneRequest() async throws {
    let written = ReminderCancelTests.Written()
    let client = client(hello: Self.helloWith, written: written)
    client.switchReminder(microspace: "/m", stamp: "s", id: "i", on: true)
    for _ in 0..<100 where written.count == 0 { try await Task.sleep(for: .milliseconds(20)) }
    #expect(written.count == 1)
  }

  @Test func theListingReadsEnabledAndAbsentMeansOn() throws {
    #expect(try prompt(#"{"id":"a"}"#).enabled)
    #expect(try prompt(#"{"id":"a","enabled":true}"#).enabled)
    #expect(try !prompt(#"{"id":"a","enabled":false}"#).enabled)
    #expect(try prompt(#"{"id":"a","enabled":1}"#).enabled, "a JSON 1 is not a bool: stays on")
  }

  @Test func offWinsThenAnInactiveAgentThenOn() throws {
    let on = try prompt(#"{"id":"a","schedule":{"every":"2h"}}"#)
    let off = try prompt(#"{"id":"a","enabled":false,"schedule":{"every":"2h"}}"#)
    #expect(off.state(agent: .idle) == .off)
    #expect(off.state(agent: .inactive) == .off, "off shows Off, not inactive")
    #expect(on.state(agent: .idle) == .on)
    #expect(on.state(agent: .inactive) == .inactive)
    #expect(on.state(agent: .exited) == .inactive)
    #expect(on.state(agent: .failed) == .inactive)
  }

  @Test func everyAgentStatusFollowsItsGroup() throws {
    let on = try prompt(#"{"id":"a","schedule":{"every":"2h"}}"#)
    for status in AgentStatus.allCases {
      let inactive = status != .activeElsewhere && status.level2() == .off
      #expect(on.state(agent: status) == (inactive ? .inactive : .on), "\(status)")
    }
    #expect(on.state(agent: .activeElsewhere) == .on, "another window's harness runs it")
    #expect(on.state(agent: .asleep) == .on, "asleep is Resting: its session lives")
  }

  @Test func aHeldAgentWithNoSessionIsInactive() throws {
    let on = try prompt(#"{"id":"a","schedule":{"every":"2h"}}"#)
    #expect(on.state(agent: .stopped, sessionRuns: true) == .on)
    #expect(on.state(agent: .stopped, sessionRuns: false) == .inactive)
    #expect(on.state(agent: .stoppedHasMail, sessionRuns: false) == .inactive)
  }

  @Test func theWordsOfEachState() {
    #expect(ReminderState.on.words == "On")
    #expect(ReminderState.off.words == "Off")
    #expect(ReminderState.inactive.words == "Off while the agent is inactive")
  }

  @Test func aPassedOneOffCannotBeSwitchedOn() throws {
    let now = try #require(PromptTime.date("2026-12-11T12:00:00+08:00"))
    let past = try prompt(#"{"id":"a","schedule":{"at":"2026-12-11T09:00:00+08:00"}}"#)
    let future = try prompt(#"{"id":"a","schedule":{"at":"2026-12-11T18:00:00+08:00"}}"#)
    let recurring = try prompt(#"{"id":"a","schedule":{"every":"2h"}}"#)
    #expect(!past.canSwitchOn(now: now))
    #expect(future.canSwitchOn(now: now))
    #expect(recurring.canSwitchOn(now: now))
  }

  @Test func onlyTheInactiveStatusHasHelpWords() {
    #expect(AgentStatus.inactive.helpWords == "Starts on mail, not on reminders")
    for status in AgentStatus.allCases where status != .inactive {
      #expect(status.helpWords == nil, "\(status)")
    }
  }
}
