import Foundation
import MacsSharedCore
import MicroProtocol
import Testing

/// The transcript's state machine: what each output shows, which gate is open, and what
/// MACS's answers become on the wire.
@MainActor
struct TranscriptTests {
  private func running() -> MicaTranscript {
    let transcript = MicaTranscript()
    transcript.started()
    return transcript
  }

  private func apply(_ transcript: MicaTranscript, _ messages: MicaMessage...) {
    for message in messages { transcript.apply(.message(message)) }
  }

  /// MICA files a submission and sends it back as an `entry`, which draws it.
  private func filed(_ transcript: MicaTranscript, _ text: String) {
    apply(transcript, .entry(MicaRecordEntry(seq: 1, at: "t", body: .user(text: text))))
  }

  @Test func aTurnReadsInOrder() {
    let t = running()
    apply(
      t, .hello(protocolVersion: 2, version: "1.57.0", features: []),
      .conversationChanged(id: "c-1"),
      .title(activity: .idle),
      .prompt(percent: 3, provider: "p", conversation: "c-1"))
    #expect(t.gate == .prompt)
    #expect(t.contextPercent == 3)
    #expect(t.provider == "p")
    #expect(t.micaVersion == "1.57.0")
    #expect(!t.isWorking)

    #expect(t.submit("hello") == .line("hello"))
    #expect(t.gate == nil)
    #expect(t.isWorking)
    filed(t, "hello")
    apply(
      t, .title(activity: .working), .thinkingDot,
      .toolBanner(name: "read-file", args: "a", attention: .plain),
      .activityEvent(text: "read-file: 3 lines"), .blankLine, .answer(text: "Hi."))
    #expect(t.activity == .working)
    #expect(
      t.entries.map(\.content) == [
        .submission("hello"),
        .tool(name: "read-file", args: "a", attention: .plain, log: ["read-file: 3 lines"]),
        .answer("Hi."),
      ])
  }

  /// Protocol 2's additions within the version: `provider-changed` sets the provider
  /// before the first prompt; deltas and a declined approval draw nothing (the whole
  /// `answer` still follows the deltas), a successful result notes its summary on its
  /// row, and usage waits for the prompt.
  @Test func protocolTwoAdditionsDrawNothingNew() {
    let t = running()
    apply(t, .providerChanged(name: "glm"))
    #expect(t.provider == "glm")
    apply(t, .providerChanged(name: ""))
    #expect(t.provider == "glm", "an empty name keeps the last one")
    apply(
      t, .toolBanner(name: "EDIT FILE", args: "a", attention: .plain, tool: "edit-file"),
      .toolResult(tool: "edit-file", ok: true, summary: "edited a"),
      .answerDelta(text: "H"), .answerDelta(text: "i."), .answer(text: "Hi."),
      .usage(MicaUsage(input: 1, output: 2)), .approvalDeclined(command: "x"))
    #expect(
      t.entries.map(\.content) == [
        .tool(name: "EDIT FILE", args: "a", attention: .plain, log: ["→ edited a"]), .answer("Hi."),
      ])
  }

  // MARK: usage

  private func prompt() -> MicaMessage {
    .prompt(percent: 0, provider: "p", conversation: "c")
  }

  @Test func aTurnsUsageIsAddedUpAndDrawnWhenThePromptReturns() {
    let t = running()
    let end = Date(timeIntervalSince1970: 1_794_000_000)
    t.now = { end }
    apply(
      t, .answer(text: "Hi."),
      .usage(MicaUsage(input: 1_000, output: 100, latencyMS: 2_500, ttftMS: 500)),
      .usage(MicaUsage(input: 1_200, output: 50, latencyMS: 1_500, ttftMS: 500)))
    #expect(t.entries.map(\.content) == [.answer("Hi.")], "nothing until the turn ends")
    apply(t, prompt())
    var expected = TurnUsage()
    expected.requests = 2
    expected.input = 2_200
    expected.output = 150
    expected.firstTokenMS = 500
    expected.streamedTokens = 150
    expected.streamingMS = 3_000
    expected.endedAt = end
    #expect(t.entries.map(\.content) == [.answer("Hi."), .turnUsage(expected)])
    #expect(
      t.text(.turnUsage(expected))
        == "2 requests · 2.2k in · 150 out · 50 tok/s · first token 0.5 s · "
        + TurnUsage.stamp(end))
  }

  /// The line ends with when the turn ended: its last live entry's `at`, else the clock.
  @Test func aTurnEndsWhenItsLastEntryWasMadeElseWhenItsEndArrived() {
    let t = running()
    t.now = { Date(timeIntervalSince1970: 0) }
    let first = MicaRecordEntry(seq: 1, at: "2026-11-09T17:15:00+11:00", body: .user(text: "hi"))
    let last = MicaRecordEntry(seq: 2, at: "2026-11-09T17:15:42+11:00", body: .user(text: "more"))
    t.apply(.message(.entry(first)))
    t.apply(.message(.entry(last)))
    apply(t, .usage(MicaUsage(output: 10)), prompt())
    let ended = t.entries.compactMap { entry -> Date? in
      if case .turnUsage(let usage) = entry.content { usage.endedAt } else { nil }
    }
    #expect(ended == [TurnUsage.date(fromRecordTime: "2026-11-09T17:15:42+11:00")])
    // The next turn has no entries of its own: the clock.
    apply(t, .usage(MicaUsage(output: 5)), prompt())
    guard case .turnUsage(let usage) = t.entries.last?.content else {
      Issue.record("expected a usage row")
      return
    }
    #expect(usage.endedAt == Date(timeIntervalSince1970: 0))
  }

  @Test func eachTurnGetsItsOwnUsageAndATurnWithoutAnyGetsNone() {
    let t = running()
    apply(t, .usage(MicaUsage(output: 10)), prompt(), prompt(), .usage(MicaUsage(output: 20)), prompt())
    let outputs = t.entries.compactMap { entry -> Int? in
      if case .turnUsage(let usage) = entry.content { usage.output } else { nil }
    }
    #expect(outputs == [10, 20])
  }

  @Test func anApprovalMidTurnDoesNotEndTheTurnsUsage() {
    let t = running()
    apply(t, .usage(MicaUsage(output: 10)), .approve(command: "git push", detail: ""))
    #expect(t.entries.isEmpty)
    _ = t.decide("y")
    apply(t, .usage(MicaUsage(output: 5)), prompt())
    guard case .turnUsage(let usage) = t.entries.last?.content else {
      Issue.record("expected a usage row")
      return
    }
    #expect(usage.output == 15 && usage.requests == 2)
  }

  @Test func anExitOrRestartDropsAnUnfinishedTurnsUsage() {
    let t = running()
    apply(t, .usage(MicaUsage(output: 10)))
    t.apply(.exited(0))
    t.started()
    apply(t, prompt())
    #expect(!t.entries.contains { if case .turnUsage = $0.content { true } else { false } })
  }

  // MARK: notice severity

  @Test func aNoticeKeepsItsStatedSeverityOrNone() {
    let t = running()
    apply(
      t, .notice(text: "[WARNING: careful]", voice: .harness, blankAfter: false, separate: true, severity: .warning),
      .notice(text: "switched", voice: .harness, blankAfter: false, separate: false))
    #expect(
      t.entries.map(\.content) == [
        .notice("[WARNING: careful]", .harness, .warning), .notice("switched", .harness, nil),
      ])
  }

  // MARK: tool-banner's arguments

  @Test func aBannersArgumentsRideItsRowThroughLogAndFailure() {
    let t = running()
    let arguments: [String: MicaJSONValue] = [
      "path": .string("a"), "old_string": .string("x"), "new_string": .string("y"),
    ]
    apply(
      t,
      .toolBanner(name: "EDIT FILE", args: "a", attention: .plain, tool: "edit-file", arguments: arguments),
      .activityEvent(text: "edits a"),
      .toolResult(tool: "edit-file", ok: false, summary: "no match"))
    #expect(
      t.entries.map(\.content) == [
        .tool(
          name: "EDIT FILE", args: "a", attention: .plain, log: ["edits a", "failed: no match"],
          arguments: arguments)
      ])
  }

  @Test func aBannersSandboxedFlagRidesItsEntry() {
    let t = running()
    apply(
      t,
      .toolBanner(name: "PUBLISH", args: "a", attention: .plain, tool: "publish-release", sandboxed: false),
      .toolBanner(name: "READ FILE", args: "a", attention: .plain, tool: "read-file"))
    #expect(t.entries.map(\.sandboxed) == [false, nil])
  }

  @Test func aRecordedCallsSandboxedFlagRidesItsReplayedEntry() {
    let t = running()
    apply(
      t,
      .history(
        MicaRecordEntry(
          seq: 1, at: "t", body: .toolCall(callID: "c", tool: "chrome-open", arguments: [:]),
          sandboxed: false)),
      .historyDone(omitted: 0))
    #expect(t.entries.compactMap(\.sandboxed) == [false])
  }

  @Test func theRecordedSessionsUsageArrivesBeforeItsPrompt() throws {
    // fx-microharness's recorded session sends `usage` after the answer and before the
    // turn's `prompt` (its core link emits a core's ui events as they come, and the
    // prompt only after `turn_end`), so the turn's usage line lands under that turn.
    let t = running()
    for line in try WireTests.fixtureLines() where !line.isCatalog && line.isOutbound {
      if let message = (line.wire as? [String: Any]).flatMap(MicaMessage.init(object:)) {
        t.apply(.message(message))
      }
    }
    let contents = t.entries.map(\.content)
    let usages = contents.indices.compactMap { i -> (Int, TurnUsage)? in
      if case .turnUsage(let usage) = contents[i] { (i, usage) } else { nil }
    }
    try #require(usages.count == 1, "one turn with usage: \(contents)")
    let (index, usage) = usages[0]
    #expect(usage.output == 5 && usage.input == 100 && usage.requests == 1)
    #expect(index > 0 && contents[index - 1] == .answer("It printed hello."))
  }

  @Test func markedNarrationIsDroppedAndTheRestKept() {
    let t = running()
    apply(
      t,
      .toolBanner(name: "RUN SHELL", args: "cargo test", attention: .plain),
      .activityEvent(text: "runs: cargo test", narration: true),
      .activityEvent(text: "network: proxy allowed crates.io"))
    #expect(
      t.entries.map(\.content) == [
        .tool(
          name: "RUN SHELL", args: "cargo test", attention: .plain,
          log: ["network: proxy allowed crates.io"])
      ])
  }

  // MARK: tool-result

  private func toolRow(_ name: String, log: [String] = []) -> MicaTranscript.Content {
    .tool(name: name, args: "a", attention: .plain, log: log)
  }

  @Test func aResultIsNotedOnItsLiveToolRow() {
    let t = running()
    apply(
      t, .toolBanner(name: "RUN SHELL", args: "a", attention: .plain, tool: "run-shell"),
      .toolResult(tool: "run-shell", ok: false, summary: "exit code 101"),
      .toolBanner(name: "RUN SHELL", args: "a", attention: .plain, tool: "run-shell"),
      .toolResult(tool: "run-shell", ok: true, summary: "exit code 0"),
      .toolBanner(name: "READ FILE", args: "a", attention: .plain, tool: "read-file"),
      .toolResult(tool: "read-file", ok: true, summary: "3 lines"),
      .toolBanner(name: "EDIT FILE", args: "a", attention: .plain, tool: "edit-file"),
      .toolResult(tool: "edit-file", ok: false, summary: ""))
    #expect(
      t.entries.map(\.content) == [
        toolRow("RUN SHELL", log: ["failed (exit 101)"]),
        toolRow("RUN SHELL"),  // a runner's success says nothing its output doesn't
        toolRow("READ FILE", log: ["→ 3 lines"]),
        toolRow("EDIT FILE", log: ["failed"]),
      ])
  }

  /// An approval (its decision row) and activity events between a call and its result
  /// don't move the note off the call's row — the replay matches, so a resumed
  /// conversation reads the same.
  @Test func aResultAfterAGateAndActivityStillFindsItsRow() {
    let t = running()
    apply(
      t, .toolBanner(name: "RUN SHELL", args: "a", attention: .stop, tool: "run-shell-unsandboxed"),
      .activityEvent(text: "asks first"), .approve(command: "a", detail: ""))
    #expect(t.decide("n") != nil)
    apply(
      t, .title(activity: .working),
      .toolResult(tool: "run-shell-unsandboxed", ok: false, summary: "declined by the human\nmore"))
    #expect(
      t.entries.first?.content
        == .tool(
          name: "RUN SHELL", args: "a", attention: .stop,
          log: ["asks first", "failed: declined by the human"]))
    #expect(t.entries.last?.content == .decision("Denied"), "the decision row in between")
  }

  @Test func aResultWithNoBannerThisTurnIsIgnored() {
    let t = running()
    apply(t, .toolResult(tool: "t", ok: false, summary: "orphan"))
    #expect(t.entries.isEmpty, "no tool row at all")

    apply(
      t, .toolBanner(name: "READ FILE", args: "a", attention: .plain, tool: "read-file"),
      .prompt(percent: 0, provider: "", conversation: ""),
      .toolResult(tool: "t", ok: false, summary: "late"))
    #expect(t.entries.map(\.content) == [toolRow("READ FILE")], "an earlier turn's row is left alone")
  }

  /// Every event arriving mid-turn restarts the working arc's decay: the pulse is
  /// stamped once before the event dispatch, so no value-binding case can shadow it
  /// (the v1.22.11 bump sat behind `case .toolBanner(…)` — unreachable, and the arc
  /// died under every tool call; the user's still spinner).
  @Test func everyMidTurnEventRestartsTheWorkingDecay() {
    let t = running()
    apply(t, .prompt(percent: 0, provider: "", conversation: ""))
    #expect(t.submit("go") == .line("go"))
    // The pulse is spaced (`pulseRedrawInterval`), so each event arrives on a clock of our own,
    // an interval after the last.
    let clock = HandClock()
    t.streamClock = { clock.now }
    t.bookStreamFlush = { _, _ in }
    clock.now += 1
    let baseline = t.thinkingPulse
    let events: [MicaMessage] = [
      .thinkingDot,
      .toolBanner(name: "run-shell", args: "echo hi", attention: .plain),
      .activityEvent(text: "runs: echo hi"),
      .progress(text: "working"),
      .progressDone(text: "done", blankAfter: false),
      .shellStarted(command: "echo hi", shared: false),
      .shellOutput(text: "hi"),
      .shellDone(command: "echo hi", code: 0),
    ]
    for event in events {
      clock.now += MicaTranscript.pulseRedrawInterval + 0.01
      apply(t, event)
    }
    #expect(t.thinkingPulse == baseline + 8)
    // Even the plain-arrival events nobody renders (stray text) are work.
    clock.now += MicaTranscript.pulseRedrawInterval + 0.01
    t.apply(.stray("noise"))
    #expect(t.thinkingPulse == baseline + 9)
    // The turn ends: the exited event itself does not bump (the working row is gone).
    let beforeExit = t.thinkingPulse
    t.apply(.exited(0))
    #expect(t.thinkingPulse == beforeExit)
  }

  /// A burst of events wakes the arc's observers once at its start and once, booked, at its
  /// end: not once an event. The decay state still records every one.
  @Test func aBurstOfEventsPulsesTheArcOnlyAtTheRateCap() {
    let t = running()
    let clock = HandClock()
    var booked: [(delay: Double, flush: @MainActor () -> Void)] = []
    t.streamClock = { clock.now }
    t.bookStreamFlush = { delay, flush in booked.append((delay, flush)) }
    clock.now += 1
    let before = t.thinkingPulse
    // Twenty events 5 ms apart: 100 ms, inside the pulse interval.
    for _ in 0..<20 {
      clock.now += 0.005
      t.apply(.message(.thinkingDot))
    }
    #expect(t.thinkingPulse == before + 1, "the first at once, the rest held")
    #expect(booked.count == 1, "one move booked for the burst's end")
    #expect(t.dotTimes.count >= 2, "the decay still records the dots, at their own times")
    clock.now += MicaTranscript.pulseRedrawInterval
    booked.first?.flush()
    #expect(t.thinkingPulse == before + 2, "the end of the burst is seen")
  }

  /// A move booked before the turn ended does nothing when it comes, even when another has
  /// been booked since (a flag alone would let the stale one fire early).
  @Test func aPulseBookedBeforeTheExitDoesNotFireAfterIt() {
    let t = running()
    let clock = HandClock()
    var booked: [@MainActor () -> Void] = []
    t.streamClock = { clock.now }
    t.bookStreamFlush = { _, flush in booked.append(flush) }
    clock.now += 1
    t.apply(.message(.thinkingDot))
    clock.now += 0.01
    t.apply(.message(.thinkingDot))
    #expect(booked.count == 1, "a move is booked for the burst's end")
    t.apply(.exited(0))
    clock.now += 0.01
    t.apply(.message(.thinkingDot))
    #expect(booked.count == 3, "the next burst books its own (and one for the model output)")
    let before = t.thinkingPulse
    booked[0]()
    #expect(t.thinkingPulse == before, "the stale one does nothing")
    booked[1]()
    #expect(t.thinkingPulse == before + 1)
  }

  /// A clock the test moves by hand.
  private final class HandClock {
    var now = Date.now.timeIntervalSinceReferenceDate + 10
  }

  @Test func thePulseIsABlanketCountOfArrivals() {
    // No gate-state cleverness: any event bumps, whatever it is and whatever the
    // gate. The working row disappears at the prompt, so nothing watches the count
    // there — the stamp can afford to be unconditional.
    let t = running()
    let before = t.thinkingPulse
    t.apply(.message(.thinkingDot))
    #expect(t.thinkingPulse == before + 1)
  }

  // MARK: Spinner state lives on the transcript (the tab-switch fix)

  /// The decay state is the transcript's, not the view's: a rebuilt WorkingRow
  /// renders the arc as it stood (the user: moving away and back must not restart it,
  /// and a STOPPED spinner must stay stopped on return).
  @Test func firstPulseSeedsADotAndLaterPulsesFoldAndAppend() {
    let t = running()
    #expect(t.dotTimes.isEmpty)
    t.noteSpinnerPulse(at: 1000)
    #expect(t.dotTimes == [1000])  // the turn's first pulse seeds — full speed
    t.noteSpinnerPulse(at: 1001)
    #expect(t.dotTimes == [1000, 1001])
    t.noteSpinnerPulse(at: 1002)
    t.noteSpinnerPulse(at: 1003)
    // Folding keeps the two most recent live dots and banks the older travel.
    #expect(t.dotTimes.count == 3)
    #expect(t.dotTimes == [1001, 1002, 1003])
    #expect(t.banked.isApproximatelyEqual(to: SpinnerPhysics.gapTravel(1)))
  }

  @Test func aDecaySpentStaysSpentAcrossAnyNumberOfRebuilds() {
    // The regression: a spinner whose 5 s decay is spent must not spin again just
    // because the tab was switched away and back (the old view reseeded on appear).
    let t = running()
    t.noteSpinnerPulse(at: 1000)
    // Any time past the decay span — however many times the view rebuilds.
    let longAfter = 1000.0 + SpinnerPhysics.decaySpan + 60
    #expect(!SpinnerPhysics.isMoving(now: longAfter, dots: t.dotTimes))
    #expect(SpinnerPhysics.position(now: longAfter, dots: t.dotTimes) == 2.5)
  }

  @Test func aBriefAwayComesBackAtTheTrueSpeed() {
    // Dots a second apart, then 1 s of quiet: still moving, at the sawtooth's
    // pace — not the full-speed restart the old reseed produced.
    let t = running()
    t.noteSpinnerPulse(at: 1000)
    t.noteSpinnerPulse(at: 1001)
    t.noteSpinnerPulse(at: 1002)
    let back = 1003.0  // the newest dot, one second later
    #expect(SpinnerPhysics.isMoving(now: back, dots: t.dotTimes))
    // The return's position is every real gap, summed — nothing restarted, nothing
    // lost: three gaps of 1 s, each 0.9 of a revolution.
    #expect(
      SpinnerPhysics.position(now: back, dots: t.dotTimes, banked: t.banked)
        .isApproximatelyEqual(to: 3 * SpinnerPhysics.gapTravel(1)))
  }

  @Test func anExitedTurnClearsTheDecayState() {
    // The next turn's first pulse must seed a FRESH arc, not inherit the last one's
    // bank — the state dies with the turn.
    let t = running()
    t.apply(.message(.thinkingDot))
    t.apply(.message(.thinkingDot))
    t.apply(.exited(0))
    #expect(t.dotTimes.isEmpty)
    #expect(t.banked == 0)
    t.started()
    t.apply(.message(.thinkingDot))
    #expect(t.dotTimes.count == 1)  // reseeded, not resumed
    #expect(t.banked == 0)
  }

  @Test func restartClearsTheDecayStateToo() {
    let t = running()
    t.apply(.message(.thinkingDot))
    t.started()
    #expect(t.dotTimes.isEmpty)
    #expect(t.banked == 0)
  }

  @Test func anEmptySubmissionSendsButShowsNothing() {
    let t = running()
    apply(t, .prompt(percent: 0, provider: "", conversation: ""))
    #expect(t.submit("") == .line(""))
    #expect(t.entries.isEmpty)
  }

  @Test func nothingIsSentWithoutTheRightGate() {
    let t = running()
    #expect(t.submit("early") == nil, "mid-turn")
    #expect(t.decide("y") == nil, "no approval open")
    apply(t, .approve(command: "rm x", detail: ""))
    #expect(t.submit("text") == nil, "an approval wants a decision")
  }

  @Test func approvalsCarryTheAnswerAndComment() {
    let t = running()
    apply(t, .title(activity: .approval), .approve(command: "git push", detail: "{}"))
    #expect(t.gate == .approve(command: "git push", detail: "{}"))
    #expect(t.gateNote == "approve? git push", "MICA's own notification wording")
    #expect(t.decide("y", comment: " go ahead ") == .decision("y: go ahead"))
    #expect(t.entries.last?.content == .decision("Approved: go ahead"))
    apply(t, .approve(command: "a", detail: ""))
    #expect(t.decide("5") == .decision("5"))
    apply(t, .approve(command: "b", detail: ""))
    #expect(t.decide("n") == .decision("n"))
    #expect(
      t.entries.suffix(2).map(\.content) == [
        .decision("Approved for 5 minutes"), .decision("Denied"),
      ])
  }

  @Test func questionsTakeAnAnswer() {
    let t = running()
    apply(t, .reply(request: "Which branch?"))
    #expect(t.gateNote == "question: Which branch?")
    #expect(t.submit("main") == .answer("main"))
    #expect(t.entries.last?.content == .submission("main"))
  }

  @Test(arguments: ["\u{1B}", "\u{03}"])
  func interruptsNeverQuitMICAFromThePrompt(key: String) {
    let t = running()
    #expect(t.input(forKeystrokes: key) == .interrupt, "mid-turn: cut it short")
    apply(t, .prompt(percent: 0, provider: "", conversation: ""))
    #expect(t.input(forKeystrokes: key) == nil, "at the prompt an interrupt would quit MICA")
    #expect(t.submit("go") == .line("go"))
    apply(t, .approve(command: "x", detail: ""))
    #expect(t.input(forKeystrokes: key) == .interrupt)
    #expect(t.gate == nil)
    #expect(t.entries.last?.content == .status("Interrupted."))
  }

  @Test func thePhonesKeystrokesAnswerTheOpenGate() {
    let t = running()
    apply(t, .prompt(percent: 0, provider: "", conversation: ""))
    #expect(t.input(forKeystrokes: "partial") == nil, "typing without Return means nothing")
    #expect(t.input(forKeystrokes: "\u{1B}[A") == nil)
    #expect(t.input(forKeystrokes: "fix it\r") == .line("fix it"))
    apply(t, .approve(command: "x", detail: ""))
    #expect(t.input(forKeystrokes: "Y\r") == .decision("y"))
    apply(t, .approve(command: "x", detail: ""))
    #expect(t.input(forKeystrokes: "n\r") == .decision("n"))
    apply(t, .reply(request: "q"))
    #expect(t.input(forKeystrokes: "an answer\r") == .answer("an answer"))
  }

  @Test func anM3ShellStreamsIntoOneEntry() {
    let t = running()
    apply(
      t, .shellStarted(command: "make", shared: true),
      .shellOutput(text: "\u{1B}[32mok\u{1B}[0m\n"),
      .shellOutput(text: "two\n"), .shellDone(command: "make", code: 2))
    #expect(
      t.entries.map(\.content) == [
        .shell(command: "make", shared: true, output: "ok\ntwo\n", code: 2)
      ])
    #expect(t.plainText == "$$ make\nok\ntwo\n[exit code 2]")
  }

  @Test func approvalsAndQuestionsShowAsActivityFromTheirGates() {
    let t = running()
    apply(t, .title(activity: .working), .approve(command: "x", detail: ""))
    #expect(t.activity == .approval, "JSONL titles say only idle and working")
    _ = t.decide("y")
    #expect(t.activity == .working, "answered: back to the last title")
    apply(t, .reply(request: "q"))
    #expect(t.activity == .question)
    apply(
      t, .title(activity: .idle),
      .prompt(percent: 0, provider: "", conversation: ""))
    #expect(t.activity == .idle)
  }

  @Test func anExitIsReportedWithItsCode() {
    let fine = running()
    fine.apply(.message(.hello(protocolVersion: 2, version: "1.57.0", features: [])))
    fine.apply(.exited(2))
    #expect(fine.entries.last?.content == .status("MICA ended (exit code 2)."))
  }

  /// The shell gate: MICA asks who runs the `$`/`$$` line, and MACS does. The gate stays
  /// open while the line runs (MICA is blocked on us), reading as work, and the pane's
  /// run draws through the `shell-*` cases exactly as MICA's own run did; the answer
  /// closes the gate.
  @Test func aShellGateStaysOpenUntilMACSAnswersWithTheRun() {
    let t = running()
    apply(
      t, .title(activity: .idle),
      .prompt(percent: 0, provider: "", conversation: ""))
    #expect(t.submit("$git status") == .line("$git status"))
    filed(t, "$git status")
    apply(t, .shell(command: "git status", shared: false, cwd: "."))
    #expect(t.gate == .shell(command: "git status", shared: false, cwd: "."))
    #expect(t.gateNote == nil, "never notifies")
    #expect(t.activity == .working, "MICA sent no working title, but the line is running")
    #expect(t.isWorking, "so Stop shows")
    apply(
      t,
      .shellStarted(command: "git status", shared: false),
      .shellOutput(text: "on \u{1B}[1mbranch\u{1B}[0m main\n"),
      .shellDone(command: "git status", code: 0))
    #expect(
      t.answerShell(output: "on \u{1B}[1mbranch\u{1B}[0m main\n", code: 0)
        == .shell(command: "git status", output: "on \u{1B}[1mbranch\u{1B}[0m main\n", code: 0),
      "MICA gets the output as it came")
    #expect(t.gate == nil)
    #expect(t.answerShell(output: "", code: 0) == nil, "answered once")
    #expect(
      t.entries.map(\.content) == [
        .submission("$git status"),
        .shell(
          command: "git status", shared: false, output: "on branch main\n", code: 0),
      ])
  }

  /// fx-microprotocol 1.62.0 and 1.65.0: the transcript keeps the conversation's working
  /// directory, the gate carries where to run, and the answer where the shell finished.
  @Test func theWorkingDirectoryRidesTheTranscriptAndTheShellGate() {
    let t = running()
    #expect(t.workingDirectory == nil, "none yet: the root")
    apply(t, .conversationChanged(id: "c-1"), .cwdChanged(cwd: "docs"))
    #expect(t.workingDirectory == "docs")
    apply(t, .shell(command: "cd fixtures", shared: false, cwd: "docs"))
    #expect(t.gate == .shell(command: "cd fixtures", shared: false, cwd: "docs"))
    #expect(
      t.answerShell(output: "", code: 0, cwd: "docs/fixtures")
        == .shell(command: "cd fixtures", output: "", code: 0, cwd: "docs/fixtures"))
    apply(t, .shell(command: "cd /tmp", shared: false, cwd: "docs"))
    #expect(
      t.answerShell(output: "", code: 0, cwdOutside: "/private/tmp")
        == .shell(command: "cd /tmp", output: "", code: 0, cwdOutside: "/private/tmp"))
  }

  @Test func onlyAShellGateTakesAShellAnswer() {
    let t = running()
    #expect(t.answerShell(output: "", code: 0) == nil)
    apply(t, .prompt(percent: 0, provider: "", conversation: ""))
    #expect(t.answerShell(output: "", code: 0) == nil)
    #expect(t.gate == .prompt)
    apply(t, .shell(command: "", shared: true, cwd: "."))
    #expect(
      t.answerShell(output: "", code: 0) == .shell(command: "", output: "", code: 0),
      "a bare $$ is answered too")
  }

  /// A `shell` gate is MACS's to answer, not the human's: nothing to submit into, no
  /// approval to decide, and ⌃C is the pane's (it stops the run, whose answer closes
  /// the gate), so the transcript sends nothing for it.
  @Test func theShellGateTakesNoHumanInput() {
    let t = running()
    apply(t, .shell(command: "ls", shared: false, cwd: "."))
    #expect(t.submit("run it yourself") == nil)
    #expect(t.decide("y") == nil)
    #expect(t.input(forKeystrokes: "yes\r") == nil)
    #expect(t.interrupt() == nil)
    #expect(t.input(forKeystrokes: "\u{03}") == nil)
    #expect(t.gate == .shell(command: "ls", shared: false, cwd: "."), "still open")
    #expect(t.plainText.isEmpty, "the gate itself shows nothing")
  }

  @Test func aNewerProtocolIsFlagged() {
    let t = running()
    t.apply(.message(.hello(protocolVersion: 3, version: "3.0.0", features: [])))
    guard case .status(let text) = t.entries.last?.content else {
      Issue.record("expected a status line")
      return
    }
    #expect(text.contains("protocol version 3"))
  }

  @Test func protocolTwoIsSpokenWithoutAWarning() {
    let t = running()
    t.apply(.message(.hello(protocolVersion: 2, version: "1.57.0", features: [])))
    #expect(t.entries.isEmpty)
    #expect(t.micaVersion == "1.57.0")
  }

  /// Phase 2 of the conversation record: the replay and the divider decode, but MACS
  /// still draws its own saved history, so they show nothing yet.
  @Test func theReplayDrawsAndTheDividerNamesTheSwitch() {
    let t = running()
    let entry = MicaRecordEntry(seq: 2, at: "2026-10-30T15:12:04+11:00", body: .user(text: "hi"))
    apply(
      t, .history(entry), .historyDone(omitted: 0),
      .conversationChanged(id: "b"), .conversationDivider(id: "b", fresh: true))
    #expect(
      t.entries.map(\.content) == [
        .submission("hi"), .historyEnd, .conversationDivider(id: "b", fresh: true),
      ])
    #expect(t.conversationID == "b")
  }

  @Test func anEmptyReplayDrawsNoLine() {
    let t = running()
    apply(t, .historyDone(omitted: 0), .prompt(percent: 0, provider: "p", conversation: "c"))
    #expect(t.entries.isEmpty)
  }

  @Test func aReplayWithoutItsDoneStillDrawsBeforeTheNextLine() {
    let t = running()
    let entry = MicaRecordEntry(seq: 1, at: "2026-10-30T15:12:04+11:00", body: .user(text: "hi"))
    apply(t, .history(entry), .answer(text: "live"))
    #expect(t.entries.map(\.content) == [.submission("hi"), .historyEnd, .answer("live")])
  }

  @Test func aRestartDropsAHalfArrivedReplay() {
    let t = running()
    let entry = MicaRecordEntry(seq: 1, at: "2026-10-30T15:12:04+11:00", body: .user(text: "old"))
    apply(t, .history(entry))
    t.started()
    apply(t, .historyDone(omitted: 0))
    #expect(t.entries.isEmpty)
  }

  @Test func progressCompletesInPlace() {
    let t = running()
    apply(
      t, .progress(text: "Compacting... "),
      .notice(text: "n", voice: .plain, blankAfter: false, separate: false),
      .progressDone(text: "done.", blankAfter: true),
      .progressDone(text: "orphan", blankAfter: false))
    #expect(
      t.entries.map(\.content) == [
        .progress("Compacting... ", done: "done."), .notice("n", .plain),
        .notice("orphan", .harness),
      ])
  }

  @Test func aLogLineWithNoToolCallIsDropped() {
    let t = running()
    apply(t, .activityEvent(text: "compaction: started"))
    #expect(t.entries.isEmpty)
  }

  @Test func theConversationComesFromAnnouncementsAndPrompts() {
    let t = running()
    apply(t, .conversationChanged(id: "c-1"))
    #expect(t.conversationID == "c-1")
    apply(t, .prompt(percent: 0, provider: "", conversation: "c-2"))
    #expect(t.conversationID == "c-2", "the prompt names the current one")
    apply(t, .prompt(percent: 0, provider: "", conversation: ""))
    #expect(t.conversationID == "c-2", "an empty one doesn't clear it")
  }

  @Test func strayAndDiagnosticTextShowsUnlessBlank() {
    let t = running()
    t.apply(.stray("warning: x"))
    t.apply(.stray("   "))
    t.apply(.diagnostic("ssh: Host key verification failed."))
    #expect(
      t.entries.map(\.content) == [
        .stray("warning: x"), .diagnostic("ssh: Host key verification failed."),
      ])
  }

  @Test func exitingClosesEverything() {
    let t = running()
    apply(t, .title(activity: .approval), .approve(command: "x", detail: ""))
    t.apply(.exited(3))
    #expect(!t.isRunning)
    #expect(t.gate == nil)
    #expect(t.activity == nil)
    #expect(t.entries.last?.content == .status("MICA ended (exit code 3)."))
    #expect(t.input(forKeystrokes: "\u{03}") == nil, "nothing to interrupt")
    t.apply(.exited(0))
    t.apply(.exited(nil))
    #expect(
      t.entries.suffix(2).map(\.content) == [.status("MICA ended."), .status("MICA was stopped.")])
  }

  @Test func entriesAreCapped() {
    let t = running()
    t.maxEntries = 3
    for n in 0..<5 { apply(t, .answer(text: "\(n)")) }
    #expect(t.entries.map(\.content) == [.answer("2"), .answer("3"), .answer("4")])
    #expect(Set(t.entries.map(\.id)).count == 3)
  }

  @Test func plainTextNamesTheAgentMicahWhenItAsks() {
    let t = running()
    apply(t, .reply(request: "Which branch?"))
    #expect(t.plainText == "Micah asks: Which branch?")
  }

  @Test func plainTextShowsTheOpenGate() {
    let t = running()
    t.note("old line")
    apply(t, .prompt(percent: 0, provider: "", conversation: ""))
    _ = t.submit("go")
    filed(t, "go")
    apply(
      t, .toolBanner(name: "run-shell", args: "ls", attention: .stop),
      .approve(command: "ls", detail: ""))
    #expect(t.plainText == "old line\n› go\n⏺ run-shell ls\nApprove? ls [y/N/5]")
    t.clear()
    #expect(t.plainText == "Approve? ls [y/N/5]")
  }

  /// The row menu's Copy/Copy from Here grab each entry's text — a status line
  /// included, the divider as the boundary it is.
  @Test func entryTextServesTheRowMenu() throws {
    let t = running()
    t.note("banked past")
    apply(t, .prompt(percent: 0, provider: "", conversation: ""))
    _ = t.submit("go")
    filed(t, "go")
    apply(t, .answer(text: "done"))
    let earlier = try #require(t.entries.first)
    let submission = try #require(t.entries.first { if case .submission = $0.content { true } else { false } })
    #expect(t.text(.status("banked past")) == "banked past")
    #expect(t.text(.historyEnd).isEmpty, "the divider is a boundary, not text")
    #expect(t.text(fromEntry: earlier.id) == "banked past\n› go\ndone")
    #expect(t.text(fromEntry: submission.id) == "› go\ndone")
    #expect(t.text(fromEntry: 9_999) == nil, "an unknown id grabs nothing")
  }

  @Test func focusRequestsCountUp() {
    let t = MicaTranscript()
    #expect(t.focusRequest == 0)
    t.requestFocus()
    t.requestFocus()
    #expect(t.focusRequest == 2)
  }

  // MARK: The queue on the transcript

  @Test func enqueueFailsWhenEmptyNotRunningOrAlreadyAtThePrompt() {
    #expect(!MicaTranscript().enqueue("x"), "not even started")

    let t = running()
    #expect(!t.enqueue("   "), "whitespace is not a message")
    #expect(t.queuedMessages.isEmpty)

    apply(t, .prompt(percent: 0, provider: "", conversation: ""))
    #expect(!t.enqueue("now"), "at the prompt: the ordinary send path owns it")
    #expect(t.queuedMessages.isEmpty)
  }

  @Test func dequeueForPromptOnlyOpensAtThePromptGate() {
    let t = running()
    apply(t, .toolBanner(name: "RUN SHELL", args: "sleep 30", attention: .stop))
    #expect(t.enqueue("queued"))
    #expect(t.dequeueForPrompt() == nil, "mid-turn: nothing drains")

    apply(t, .prompt(percent: 0, provider: "", conversation: ""))
    #expect(t.dequeueForPrompt() == "queued")
    #expect(t.dequeueForPrompt() == nil, "draining is one-shot per prompt")
  }

  @Test func recallAndRemoveLeaveTheQueueConsistent() {
    let t = running()
    apply(t, .toolBanner(name: "RUN SHELL", args: "sleep 30", attention: .stop))
    t.enqueue("first")
    t.enqueue("second")

    #expect(t.removeQueued(at: 9) == nil, "out of bounds removes nothing")
    #expect(t.recallQueuedHead() == "first")
    #expect(t.queuedMessages == ["second"])
  }
}

extension Double {
  /// Compares within 1e-9: the spinner physics is analytic; only floating-point rounding
  /// separates exact from approximate.
  func isApproximatelyEqual(to other: Double) -> Bool {
    abs(self - other) < 1e-9
  }
}
