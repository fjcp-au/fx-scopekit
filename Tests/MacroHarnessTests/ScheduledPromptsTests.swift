import Foundation
import Testing

@testable import MacroHarness

/// Scheduled prompts (fx-microprotocol 7.20.0, `docs/scheduled-prompts.md`): the event, the
/// model per microspace and the schedule's words.
struct ScheduledPromptsTests {
  private let melbourne = TimeZone(identifier: "Australia/Melbourne")!
  private let now = ISO8601DateFormatter().date(from: "2026-12-02T09:00:00+11:00")!

  private func prompt(
    _ id: String, label: String = "check", due: String, schedule: PromptSchedule = .init(every: "2h")
  ) -> ScheduledPrompt {
    ScheduledPrompt(
      id: id, stamp: "s", name: "engineer", prompt: "do it", label: label, schedule: schedule,
      nextDue: due)
  }

  @Test func theEventDecodes() throws {
    let line = """
      {"type":"scheduled-prompts","microspace":"/m","prompts":[\
      {"id":"p1","stamp":"20261201","name":"engineer","address":"scki/engineer","prompt":"run the tests",\
      "label":"tests","schedule":{"every":"2h","grace":"30m"},"created":"2026-12-01T10:00:00+11:00",\
      "next_due":"2026-12-02T12:00:00+11:00","last_ran":"2026-12-02T10:00:00+11:00"},\
      {"nope":1},\
      {"id":"p2","schedule":{"at":"2026-12-03T18:00:00+11:00"},"next_due":"2026-12-03T18:00:00+11:00"}]}
      """
    guard case .scheduledPrompts(let microspace, let prompts)? = HarnessMessage(line: line) else {
      Issue.record("not decoded")
      return
    }
    #expect(microspace == "/m")
    #expect(prompts.map(\.id) == ["p1", "p2"], "one with no id is skipped")
    #expect(prompts[0].address == "scki/engineer")
    #expect(prompts[0].schedule == PromptSchedule(every: "2h", grace: "30m"))
    #expect(prompts[0].lastRan == "2026-12-02T10:00:00+11:00")
    #expect(prompts[1].name == "" && prompts[1].address == nil && prompts[1].lastRan == nil)
  }

  @Test func anEmptyListDecodesAndClears() throws {
    guard
      case .scheduledPrompts(_, let prompts)? = HarnessMessage(
        line: #"{"type":"scheduled-prompts","microspace":"/m","prompts":[]}"#)
    else {
      Issue.record("not decoded")
      return
    }
    var board = ScheduledPromptBoard()
    board.apply(microspace: "/m", prompts: [self.prompt("p", due: "2026-12-02T12:00:00+11:00")])
    #expect(board.hasPrompts(for: "/m"))
    board.apply(microspace: "/m", prompts: prompts)
    #expect(!board.hasPrompts(for: "/m"))
    #expect(board == ScheduledPromptBoard())
  }

  @Test func theBoardSortsByNextDueAndCountsPerMicrospace() {
    var board = ScheduledPromptBoard()
    board.apply(
      microspace: "/m",
      prompts: [
        prompt("late", due: "2026-12-03T09:00:00+11:00"),
        prompt("soon", due: "2026-12-02T12:00:00+11:00"),
        prompt("odd", due: "garbage"),
        prompt("sameB", label: "b", due: "2026-12-02T15:00:00+11:00"),
        prompt("sameA", label: "a", due: "2026-12-02T15:00:00+11:00"),
      ])
    board.apply(microspace: "/other", prompts: [prompt("x", due: "2026-12-02T12:00:00+11:00")])
    #expect(board.prompts(for: "/m").map(\.id) == ["soon", "sameA", "sameB", "late", "odd"])
    #expect(board.count(for: "/m") == 5 && board.count(for: "/other") == 1)
    #expect(board.rowTitle(for: "/m") == "Schedule (5)")
    #expect(!board.hasPrompts(for: "/none"))
  }

  @Test func theScheduleIsSaidInWords() {
    #expect(PromptSchedule(every: "2h").words(timeZone: melbourne) == "every 2h")
    #expect(PromptSchedule(calendar: "weekdays 09:00").words(timeZone: melbourne) == "weekdays 09:00")
    #expect(PromptSchedule(calendar: "mon,thu 08:30").words(timeZone: melbourne) == "mon,thu 08:30")
    #expect(
      PromptSchedule(at: "2026-12-01T18:00:00+11:00").words(timeZone: melbourne) == "once at 18:00 Tue")
    #expect(
      PromptSchedule(at: "2026-12-01T18:00:00+11:00").words(timeZone: TimeZone(identifier: "UTC")!)
        == "once at 07:00 Tue", "the time is shown in the zone asked for")
    #expect(PromptSchedule(at: "soonish").words(timeZone: melbourne) == "once at soonish")
    #expect(PromptSchedule().words(timeZone: melbourne) == "no schedule")
  }

  @Test func theNextDueIsTheTimeTodayAndTheDayOtherwise() {
    #expect(
      prompt("a", due: "2026-12-02T18:00:00+11:00").nextDueText(now: now, timeZone: melbourne) == "18:00")
    #expect(
      prompt("a", due: "2026-12-04T09:30:00+11:00").nextDueText(now: now, timeZone: melbourne)
        == "Fri 4 Dec 09:30")
    #expect(prompt("a", due: "garbage").nextDueText(now: now, timeZone: melbourne) == "")
  }

  @Test func anAgentsWordsAreCleanedForDisplay() {
    let p = ScheduledPrompt(
      id: "p", name: "eng\u{202E}ineer", prompt: "line\nbreak", label: "")
    #expect(!p.shownAgent.contains("\u{202E}"))
    #expect(!p.shownLabel.contains("\n"))
    #expect(ScheduledPrompt(id: "q").shownLabel == "(no label)")
  }

  @Test func theBoardIsKeyedByAgentStampAcrossMicrospaces() {
    func mine(_ id: String, stamp: String, due: String) -> ScheduledPrompt {
      ScheduledPrompt(id: id, stamp: stamp, label: id, nextDue: due)
    }
    var board = ScheduledPromptBoard()
    board.apply(
      microspace: "/m",
      prompts: [
        mine("b", stamp: "s1", due: "2026-12-02T15:00:00+11:00"),
        mine("a", stamp: "s1", due: "2026-12-02T12:00:00+11:00"),
        mine("c", stamp: "s2", due: "2026-12-02T12:00:00+11:00"),
        mine("n", stamp: "", due: "2026-12-02T12:00:00+11:00"),
      ])
    board.apply(microspace: "/o", prompts: [mine("d", stamp: "s1", due: "2026-12-02T13:00:00+11:00")])
    #expect(board.reminders(forStamp: "s1").map(\.id) == ["a", "d", "b"])
    #expect(board.hasReminders(stamp: "s2") && !board.hasReminders(stamp: "s3"))
    #expect(!board.hasReminders(stamp: ""), "an entry with no stamp belongs to no agent")
    board.apply(microspace: "/m", prompts: [])
    #expect(board.reminders(forStamp: "s1").map(\.id) == ["d"])
    #expect(!board.hasReminders(stamp: "s2"))
  }

  private func due(in seconds: TimeInterval, queued: Bool = false) -> ScheduledPrompt {
    ScheduledPrompt(
      id: "p", nextDue: ISO8601DateFormatter().string(from: now.addingTimeInterval(seconds)),
      queued: queued)
  }

  private func words(_ seconds: TimeInterval) -> String {
    due(in: seconds).rowTime(now: now, timeZone: melbourne)
  }

  @Test func aRowCountsDownAndSaysDueInTheAgentsTimeZone() {
    var p = ScheduledPrompt(id: "p", label: "tests", nextDue: "2026-12-02T20:00:00+11:00")
    #expect(p.rowTime(now: now, timeZone: melbourne) == "in 11h")
    #expect(p.clockText(now: now, timeZone: melbourne) == "20:00")
    p.nextDue = "2026-12-08T09:00:00+11:00"
    #expect(p.rowTime(now: now, timeZone: melbourne) == "in 6d")
    #expect(p.clockText(now: now, timeZone: melbourne) == "Tue 09:00")
    p.queued = true
    #expect(p.rowTime(now: now, timeZone: melbourne) == "due Tue 09:00")
    p.queued = false
    p.nextDue = "2026-12-02T08:00:00+11:00"
    #expect(p.rowTime(now: now, timeZone: melbourne) == "due 08:00", "next_due has passed")
    p.nextDue = "garbage"
    #expect(p.rowTime(now: now, timeZone: melbourne) == "")
    #expect(p.clockText(now: now, timeZone: melbourne) == "")
  }

  @Test func theCountdownRoundsUpAtExactEdges() {
    #expect(words(1) == "in 1m")
    #expect(words(60) == "in 1m")
    #expect(words(61) == "in 2m")
    #expect(words(12 * 60) == "in 12m")
    #expect(words(12 * 60 + 1) == "in 13m")
    #expect(words(59 * 60 + 1) == "in 1h")
    #expect(words(3600) == "in 1h")
    #expect(words(3601) == "in 1h 1m")
    #expect(words(2 * 3600 + 5 * 60) == "in 2h 5m")
    #expect(words(1439 * 60) == "in 23h 59m")
    #expect(words(1439 * 60 + 1) == "in 1d")
    #expect(words(1440 * 60) == "in 1d")
    #expect(words(1440 * 60 + 1) == "in 1d 1h")
    #expect(words(3 * 86400 + 4 * 3600) == "in 3d 4h")
    #expect(words(3 * 86400 + 4 * 3600 + 1) == "in 3d 5h")
    #expect(words(0) == "due 09:00")
    #expect(due(in: 600, queued: true).rowTime(now: now, timeZone: melbourne) == "due 09:10")
  }

  @Test func theWordsChangeAtTheNextWholeMinuteBeforeNextDue() {
    func change(_ seconds: TimeInterval) -> TimeInterval? {
      due(in: seconds).nextWordsChange(now: now).map { $0.timeIntervalSince(now) }
    }
    #expect(change(125) == 5, "in 3m until 2m, 5 s on")
    #expect(change(120) == 60, "exactly 2m: in 2m until 1m")
    #expect(change(121) == 1)
    #expect(change(119) == 59)
    #expect(change(61) == 1)
    #expect(change(60) == nil, "a minute or less left: the Due span takes over")
    #expect(change(30) == nil)
    #expect(change(-5) == nil)
    let text = due(in: 125).rowTime(now: now, timeZone: melbourne)
    let after = due(in: 125).rowTime(now: now.addingTimeInterval(5), timeZone: melbourne)
    #expect(text == "in 3m" && after == "in 2m")
    #expect(ScheduledPrompt(id: "p", nextDue: "garbage").nextWordsChange(now: now) == nil)
  }

  @Test func queuedDecodesAndDefaultsToFalse() throws {
    let on = ScheduledPrompt(object: ["id": "a", "queued": true])
    let off = ScheduledPrompt(object: ["id": "b"])
    #expect(on?.queued == true && off?.queued == false)
  }

  @Test func aCallDecodesAndAPromptHasNone() throws {
    let line = """
      {"type":"scheduled-prompts","microspace":"/m","prompts":[\
      {"id":"c1","label":"sweep","call":{"tool":"run-shell","args":{"command":"git status","unsandboxed":true}},\
      "timeout":300,"last_exit":2,"running":true,"next_due":"2026-12-02T12:00:00+11:00"},\
      {"id":"c2","call":{"tool":"swift-test"},"last_exit":-1},\
      {"id":"c3","call":{"args":{}}},\
      {"id":"p1","prompt":"hello"}]}
      """
    guard case .scheduledPrompts(_, let prompts)? = HarnessMessage(line: line) else {
      Issue.record("not decoded")
      return
    }
    #expect(prompts.map(\.id) == ["c1", "c2", "c3", "p1"])
    #expect(prompts[0].call == ReminderCall(tool: "run-shell", command: "git status", unsandboxed: true))
    #expect(prompts[0].timeout == 300 && prompts[0].lastExit == 2 && prompts[0].running)
    #expect(prompts[1].call == ReminderCall(tool: "swift-test"))
    #expect(prompts[2].call == nil, "a call with no tool is dropped")
    #expect(prompts[3].call == nil && prompts[3].timeout == nil && prompts[3].lastExit == nil)
    #expect(!prompts[3].running && !prompts[3].runsCall && prompts[0].runsCall)
  }

  @Test func theCallFieldsReadStrictJSONTypes() {
    // parsed from JSON text, as on the wire: JSONSerialization bridges a JSON 1 to a Bool too
    func decode(_ json: String) -> ScheduledPrompt? {
      let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
      return object.flatMap { ScheduledPrompt(object: $0) }
    }
    let odd = decode(
      #"{"id":"a","call":{"tool":"run-shell","args":{"command":"x","unsandboxed":1}},"timeout":true,"last_exit":true,"running":1}"#
    )
    #expect(odd?.call?.unsandboxed == false, "a number is not true")
    #expect(odd?.timeout == nil && odd?.lastExit == nil && odd?.running == false)
    let good = decode(
      #"{"id":"b","call":{"tool":"run-shell","args":{"unsandboxed":true}},"timeout":5,"last_exit":0,"running":true}"#
    )
    #expect(good?.call?.unsandboxed == true && good?.timeout == 5)
    #expect(good?.lastExit == 0 && good?.running == true)
  }

  @Test func aCallIsShownInWords() {
    let shell = ScheduledPrompt(
      id: "a", call: ReminderCall(tool: "run-shell", command: "git status"), timeout: 300, lastExit: 0)
    #expect(shell.shownAction == "git status" && shell.shownLabel == "git status")
    #expect(shell.timeoutText == "5 min" && shell.lastExitText == "ok")
    let script = ScheduledPrompt(id: "b", call: ReminderCall(tool: "swift-test"), lastExit: -1)
    #expect(script.shownAction == "swift-test" && script.timeoutText == "60 s")
    #expect(script.lastExitText == "timed out or lost")
    #expect(ScheduledPrompt(id: "c", call: ReminderCall(tool: "x"), timeout: 90, lastExit: 3).timeoutText == "90 s")
    #expect(ScheduledPrompt(id: "c", call: ReminderCall(tool: "x"), lastExit: 3).lastExitText == "exit 3")
    let waiting = ScheduledPrompt(id: "d", call: ReminderCall(tool: "x"))
    #expect(waiting.lastExitText == "")
    let prompt = ScheduledPrompt(id: "e", prompt: "do it", timeout: 5, lastExit: 1)
    #expect(prompt.shownAction == "do it" && prompt.timeoutText == "" && prompt.lastExitText == "")
  }

  @Test func theReminderCallsFeatureHasItsName() {
    #expect(HarnessFeature.reminderCalls == "reminder-calls")
  }
}
