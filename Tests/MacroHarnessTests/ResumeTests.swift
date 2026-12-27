import Foundation
import MacroHarness
import Testing

/// The resume session (fx-microprotocol 5.7.0, `docs/resume-queue.md`), against its fixture
/// `docs/fixtures/resume-session.jsonl` (copied as `Fixtures/resume-session.jsonl`): the
/// decoders, the requests, the strip's words and buttons, the notices, the model, and the
/// Quit dialog's words.
/// The fixture's lines: its direction, and its wire object as JSON text (sorted keys, as
/// `HarnessJSON.line` writes them).
private func resumeFixtureLines() throws -> [(dir: String, wire: String)] {
  let url = try #require(
    Bundle.module.url(
      forResource: "resume-session", withExtension: "jsonl", subdirectory: "Fixtures"))
  // the queue of an agent held for its shells alone (fx-microprotocol 8.4.0, `why` "shells")
  // is left out: these tests follow the snapshots before it (`ResumeShellsTests` covers it)
  return try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
    .filter { !$0.contains("\"why\":\"shells\"") }.map { line in
    let object = try #require(
      JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
    let wire = try #require(object["wire"])
    let data = try JSONSerialization.data(
      withJSONObject: wire, options: [.sortedKeys, .withoutEscapingSlashes])
    return (object["dir"] as? String ?? "", String(decoding: data, as: UTF8.self))
  }
}

@Suite struct ResumeWireTests {
  private func lines() throws -> [(dir: String, wire: String)] { try resumeFixtureLines() }

  /// The fixture's snapshots, in order.
  private func snapshots() throws -> [ResumeSnapshot] {
    try lines().filter { $0.dir == "down" }.map { line in
      guard case .queue(let snapshot)? = HarnessResumeEvent(payload: line.wire) else {
        Issue.record("not a snapshot: \(line.wire)")
        throw CancellationError()
      }
      return snapshot
    }
  }

  private let melbourne = TimeZone(identifier: "Australia/Melbourne")!
  private var now: Date { ISO8601DateFormatter().date(from: "2026-11-20T09:30:00+11:00")! }

  private func entry(_ snapshot: ResumeSnapshot, _ name: String) throws -> ResumeEntry {
    try #require(snapshot.entries.first { $0.name == name })
  }

  // MARK: The fixture

  @Test func everyDownLineIsASnapshot() throws {
    #expect(try snapshots().count == 12)
  }

  @Test func theUpLinesAreWhatTheRequestsSend() throws {
    let up = try lines().filter { $0.dir == "up" }.map(\.wire)
    let proxy = ResumeTarget(microspace: "gateway/fx-microproxy", stamp: "2026-11-19-163000+1100")
    let maha = ResumeTarget(microspace: "microagent/fx-microharness", stamp: "2026-11-19-143000+1100")
    #expect(
      up == [
        HarnessResumeInput.pause.payload, HarnessResumeInput.skip(maha).payload,
        HarnessResumeInput.go().payload, HarnessResumeInput.go(proxy).payload,
        HarnessResumeInput.skipAll.payload, HarnessResumeInput.goAll.payload,
        // the fixture's refused go: a conversation and all together, which the app never sends
        #"{"all":true,"microspace":"gateway/fx-microproxy","stamp":"2026-11-19-163000+1100","type":"resume-go"}"#,
      ])
  }

  @Test func theRequestsPayloads() {
    let target = ResumeTarget(microspace: "a/b", stamp: "s")
    #expect(HarnessResumeInput.pause.payload == #"{"type":"resume-pause"}"#)
    #expect(HarnessResumeInput.go().payload == #"{"type":"resume-go"}"#)
    #expect(
      HarnessResumeInput.go(target).payload
        == #"{"microspace":"a/b","stamp":"s","type":"resume-go"}"#)
    #expect(
      HarnessResumeInput.skip(target).payload
        == #"{"microspace":"a/b","stamp":"s","type":"resume-skip"}"#)
    #expect(HarnessResumeInput.skipAll.payload == #"{"all":true,"type":"resume-skip"}"#)
  }

  @Test func theFirstSnapshotIsEmptyAndDropsTheStrip() throws {
    let first = try #require(try snapshots().first)
    #expect(first == .empty)
    #expect(!first.showsStrip)
    let all = try snapshots()
    #expect(all[all.count - 2] == .empty)
  }

  @Test func theDoneQueueKeepsWhatItResumed() throws {
    let last = try #require(try snapshots().last)
    #expect(last.entries.isEmpty)
    #expect(last.resumed.map(\.displayName) == ["comms", "mitp work"])
    #expect(last.resumed[0].address == "arch/comms" && last.resumed[0].why == .standing)
    #expect(last.resumed[1].why == .midTurn)
  }

  @Test func theRelaunchSnapshot() throws {
    let queue = try snapshots()[1]
    #expect(queue.state == .running)
    #expect(queue.entries.count == 5)
    let comms = try entry(queue, "comms")
    #expect(comms.why == .standing)
    #expect(comms.address == "arch/comms")
    #expect(comms.state == .starting)
    #expect(comms.since == nil)
    let mitp = try entry(queue, "mitp work")
    #expect(mitp.why == .midTurn)
    #expect(mitp.since == "2026-11-20 09:08:12+11:00")
    #expect(mitp.target == ResumeTarget(microspace: "_common/fx-microprotocol", stamp: "2026-11-19-101500+1100"))
    #expect(queue.showsStrip)
    #expect(queue.stripText == "Resuming: 2 running, 3 queued")
    #expect(queue.queueNote(now: now, timeZone: melbourne) == nil)
    #expect(queue.controls == ResumeControls(pause: true, resumeNow: false, skipAll: true))
  }

  @Test func aPausedQueueCanResumeNowAndNotPause() throws {
    let queue = try snapshots()[2]
    #expect(queue.state == .paused)
    #expect(queue.queueNote(now: now, timeZone: melbourne) == "Paused: nothing new starts")
    #expect(queue.controls == ResumeControls(pause: false, resumeNow: true, skipAll: true, startAll: true))
  }

  @Test func aSkippedEntryStaysListedAndCannotBeSkippedAgain() throws {
    let queue = try snapshots()[3]
    let maha = try entry(queue, "maha")
    #expect(maha.state == .skipped)
    #expect(queue.stripText == "Resuming: 2 running, 2 queued, 1 skipped")
    #expect(queue.controls(for: maha) == ResumeEntryControls(skip: false, startNow: false))
    #expect(queue.words(for: maha, now: now, timeZone: melbourne) == "Skipped: not resumed")
    let nano = try entry(queue, "nano")
    // queued: Start this one is on (104536)
    #expect(queue.controls(for: nano) == ResumeEntryControls(skip: true, startNow: true))
    let comms = try entry(queue, "comms")
    #expect(queue.controls(for: comms) == ResumeEntryControls(skip: false, startNow: false))
  }

  @Test func theQueueIsRunningAgainAfterGo() throws {
    let queue = try snapshots()[4]
    #expect(queue.state == .running)
    #expect(queue.controls.resumeNow == false)
  }

  @Test func singlePaceIsANoteAndAHeldCapEntryCanBeStartedAlone() throws {
    let queue = try snapshots()[5]
    #expect(queue.state == .running)
    #expect(queue.pace == .single)
    #expect(
      queue.queueNote(now: now, timeZone: melbourne)
        == "Starting one at a time to keep to the usage pace")
    #expect(queue.stripText == "Resuming: 1 running, 1 queued, 1 held, 1 skipped")
    let proxy = try entry(queue, "proxy")
    #expect(proxy.state == .held)
    #expect(proxy.reason == .cap)
    #expect(queue.controls(for: proxy) == ResumeEntryControls(skip: true, startNow: true))
    let words = queue.words(for: proxy, now: now, timeZone: melbourne)
    #expect(words.hasPrefix("Held: its microspace already has as many agents as it allows."))
    #expect(words.contains("Start this one starts it now. Resume now won't."))
  }

  @Test func aHeldQueueNamesWhenItResetsAndAFailedEntryItsDetail() throws {
    let queue = try snapshots()[7]
    #expect(queue.state == .held)
    #expect(queue.reason == .rejected)
    #expect(queue.resetsAt == 1_796_083_200)
    #expect(
      queue.queueNote(now: now, timeZone: melbourne)
        == "Held until the usage limit resets, at Tue 1 Dec 11:00")
    // The same day: the clock alone.
    let sameDay = ISO8601DateFormatter().date(from: "2026-12-01T10:00:00+11:00")!
    #expect(
      queue.queueNote(now: sameDay, timeZone: melbourne)
        == "Held until the usage limit resets, at 11:00")
    // Held by rejected: Resume now does nothing, Start all lifts it (decision 2).
    #expect(queue.controls == ResumeControls(pause: false, resumeNow: false, skipAll: true, startAll: true))
    let nano = try entry(queue, "nano")
    #expect(nano.reason == .rejected)
    #expect(queue.controls(for: nano) == ResumeEntryControls(skip: true, startNow: true))
    #expect(
      queue.words(for: nano, now: now, timeZone: melbourne)
        == "Held until the usage limit resets, at Tue 1 Dec 11:00. Start this one or Start all starts it now; Resume now won't.")
    let proxy = try entry(queue, "proxy")
    #expect(proxy.state == .failed)
    #expect(proxy.detail == "the conversation's lock is held by another process")
    #expect(
      queue.words(for: proxy, now: now, timeZone: melbourne)
        == "Couldn't start: the conversation's lock is held by another process")
    #expect(queue.controls(for: proxy) == ResumeEntryControls(skip: false, startNow: false))
    #expect(queue.stripText == "Resuming: 1 running, 1 held, 1 skipped, 1 failed")
  }

  @Test func skippingAllLeavesNothingToSkip() throws {
    let queue = try snapshots()[8]
    #expect(queue.controls.skipAll == false)
    #expect(queue.count(.skipped) == 2)
  }

  // MARK: What the wire may add

  /// `paced` (fx-microprotocol 6.16.0): the pacer has some free slots, fewer than the queue's cap.
  @Test func pacedIsANoteToo() throws {
    let payload = #"{"type":"resume-queue","state":"running","pace":"paced","entries":[]}"#
    guard case .queue(let snapshot)? = HarnessResumeEvent(payload: payload) else {
      Issue.record("not a snapshot")
      return
    }
    #expect(snapshot.pace == .paced)
    #expect(
      snapshot.queueNote(now: now, timeZone: melbourne)
        == "Starting a few at a time to keep to the usage pace")
  }

  @Test func unknownValuesReadAsOther() throws {
    let payload = """
      {"type":"resume-queue","state":"napping","reason":"vibes","pace":"glacial","entries":[\
      {"microspace":"m","stamp":"s1","why":"whim","state":"levitating","reason":"mood","extra":1},\
      {"microspace":"m","stamp":"s2","state":"held","reason":"crash-loop"},\
      {"stamp":"no-microspace","state":"queued"},\
      "not an object"]}
      """
    guard case .queue(let snapshot)? = HarnessResumeEvent(payload: payload) else {
      Issue.record("not a snapshot")
      return
    }
    #expect(snapshot.state == .unknown)
    #expect(snapshot.reason == .other)
    #expect(snapshot.pace == .other)
    #expect(snapshot.entries.count == 2)
    #expect(snapshot.entries[0].why == .other)
    #expect(snapshot.entries[0].state == .unknown)
    #expect(snapshot.entries[0].reason == .other)
    #expect(snapshot.entries[1].reason == .crashLoop)
    #expect(snapshot.entries[1].why == .other)
    #expect(snapshot.queueNote(now: now, timeZone: melbourne) == nil)
    #expect(snapshot.words(for: snapshot.entries[0]) == "Waiting")
  }

  @Test func absentEntriesReadAsEmptyAndAnotherTypeIsUnknown() {
    guard case .queue(let snapshot)? = HarnessResumeEvent(payload: #"{"type":"resume-queue"}"#)
    else {
      Issue.record("not a snapshot")
      return
    }
    // No entries, no strip; an absent `state` is one this build doesn't know.
    #expect(snapshot.entries.isEmpty)
    #expect(!snapshot.showsStrip)
    #expect(snapshot.state == .unknown)
    #expect(
      HarnessResumeEvent(payload: #"{"type":"resume-tea"}"#) == .unknown(type: "resume-tea"))
    #expect(HarnessResumeEvent(payload: "[1]") == nil)
    #expect(HarnessResumeEvent(payload: "nonsense") == nil)
  }

  @Test func theResumedListDecodesOnADoneQueueAndIsOptional() {
    let done = """
      {"type":"resume-queue","state":"running","entries":[],"resumed":[\
      {"microspace":"_common/mitp","stamp":"2026-11-19-101500+1100","name":"mitp work",\
      "address":"mitp/work","why":"mid-turn"},\
      {"microspace":"m","stamp":"s2","name":"","why":"something-new"},\
      {"microspace":"m"},\
      {"microspace":"m","stamp":"s3","name":"a\\u202Eb","address":"x/y"}]}
      """
    guard case .queue(let snapshot)? = HarnessResumeEvent(payload: done) else {
      Issue.record("not a snapshot")
      return
    }
    #expect(snapshot.entries.isEmpty)
    #expect(snapshot.resumed.map(\.stamp) == ["2026-11-19-101500+1100", "s2", "s3"], "no stamp: skipped")
    #expect(snapshot.resumed[0].name == "mitp work" && snapshot.resumed[0].address == "mitp/work")
    #expect(snapshot.resumed[0].why == .midTurn)
    #expect(snapshot.resumed[1].name == nil && snapshot.resumed[1].displayName == "s2", "empty reads as nil")
    #expect(snapshot.resumed[1].why == ResumeWhy.other)
    #expect(snapshot.resumed[2].name == "ab" && snapshot.resumed[2].displayName == "ab")
    let old = ResumeSnapshot(
      payload: "{\"type\":\"resume-queue\",\"state\":\"running\",\"entries\":[]}")
    #expect(old?.resumed == [])
    #expect(ResumeSnapshot.empty.resumed.isEmpty)
  }

  @Test func aLinkedFolderHoldDecodesAndHasItsWords() {
    let payload = """
      {"type":"resume-queue","state":"running","entries":[\
      {"microspace":"m","stamp":"s1","state":"held","reason":"linked-folder"}]}
      """
    guard case .queue(let snapshot)? = HarnessResumeEvent(payload: payload) else {
      Issue.record("not a snapshot")
      return
    }
    let entry = snapshot.entries[0]
    #expect(entry.reason == .linkedFolder)
    #expect(ResumeHoldReason(rawValue: "linked-folder") == .linkedFolder)
    let words = snapshot.words(for: entry, now: now, timeZone: melbourne)
    #expect(words.contains("is a link"))
    #expect(words.contains("Macromail won't follow"))
    #expect(!ResumeHoldReason.linkedFolder.clearedByResumeNow)
    #expect(!ResumeHoldReason.linkedFolder.canStartAlone)
    #expect(!words.contains("Start this one"))
    #expect(!snapshot.controls(for: entry).startNow)
    #expect(snapshot.controls(for: entry).skip)
    #expect(ResumeHoldReason.linkedFolder.shortWords == "a folder on its mail's way is a link")
  }

  @Test func aPacerHoldDecodesAndHasItsWords() {
    let payload = """
      {"type":"resume-queue","state":"held","reason":"pacer","entries":[\
      {"microspace":"m","stamp":"s1","state":"held","reason":"load"}]}
      """
    guard case .queue(let snapshot)? = HarnessResumeEvent(payload: payload) else {
      Issue.record("not a snapshot")
      return
    }
    #expect(snapshot.reason == .pacer)
    #expect(ResumeHoldReason(rawValue: "pacer") == .pacer)
    #expect(snapshot.queueNote(now: now, timeZone: melbourne)?.contains("pacer frees a slot") == true)
    #expect(ResumeHoldReason.pacer.canStartAlone)
    #expect(!ResumeHoldReason.pacer.clearedByResumeNow)
    #expect(ResumeHoldReason.pacer.shortWords == "the pacer has no slot free")
  }

  @Test func eachHoldReasonHasWords() {
    let reasons: [ResumeHoldReason] = [
      .ask, .rejected, .load, .cap, .age, .crashLoop, .locked, .linkedFolder, .pacer, .other,
    ]
    for reason in reasons {
      let queue = ResumeSnapshot(
        entries: [ResumeEntry(microspace: "m", stamp: "s", state: .held, reason: reason)])
      #expect(!queue.words(for: queue.entries[0], now: now, timeZone: melbourne).isEmpty)
      #expect(!reason.shortWords.isEmpty)
    }
    #expect(ResumeHoldReason.ask.clearedByResumeNow)
    #expect(!ResumeHoldReason.cap.clearedByResumeNow)
    #expect(ResumeHoldReason.rejected.canStartAlone)
    #expect(ResumeHoldReason.load.canStartAlone)
    #expect(ResumeHoldReason.age.canStartAlone)
  }

  @Test func anAskHoldWaitsForResumeNow() {
    let held = ResumeSnapshot(
      state: .held, reason: .ask,
      entries: [ResumeEntry(microspace: "m", stamp: "s", state: .held, reason: .ask)])
    #expect(held.controls == ResumeControls(pause: false, resumeNow: true, skipAll: true, startAll: true))
    #expect(
      held.queueNote(now: now, timeZone: melbourne) == "Waiting for you to press Resume now")
    #expect(held.words(for: held.entries[0]) == "Waiting for you. Resume now or Start all starts it.")
  }

  // MARK: Notices

  @Test func noticesFollowTheFixture() throws {
    let s = try snapshots()
    func notices(_ from: ResumeSnapshot?, _ to: ResumeSnapshot) -> [String] {
      to.notices(since: from, now: now, timeZone: melbourne).map(\.text)
    }
    #expect(notices(nil, s[0]).isEmpty)
    #expect(notices(nil, s[1]).isEmpty)
    #expect(notices(s[1], s[2]).isEmpty)
    #expect(notices(s[2], s[2]).isEmpty)
    #expect(notices(s[2], s[3]) == ["maha was skipped"])
    #expect(notices(s[4], s[5]) == ["proxy is held: its microspace is full"])
    #expect(notices(s[5], s[6]).isEmpty)
    // nano is held for the queue's own reason: the queue's notice covers it.
    #expect(
      notices(s[6], s[7]) == [
        "Resuming: Held until the usage limit resets, at Tue 1 Dec 11:00",
        "proxy didn't start: the conversation's lock is held by another process",
      ])
    #expect(notices(s[7], s[8]) == ["nano was skipped"])
    #expect(notices(s[8], s[9]).isEmpty)
    // A front end attached late: what is held or failed, and not what the user skipped.
    #expect(
      notices(nil, s[8]) == [
        "Resuming: Held until the usage limit resets, at Tue 1 Dec 11:00",
        "proxy didn't start: the conversation's lock is held by another process",
      ])
    #expect(notices(nil, s[3]).isEmpty)
  }

  @Test func theNoticeKinds() throws {
    let s = try snapshots()
    let kinds = s[7].notices(since: s[6], now: now, timeZone: melbourne).map(\.kind)
    #expect(kinds == [.queueHeld, .failed])
    let failed = s[7].notices(since: s[6], now: now, timeZone: melbourne)[1]
    #expect(failed.entryID == "gateway/fx-microproxy|2026-11-19-163000+1100")
    #expect(ResumeNotice.title == "Resumer")
  }

  @Test func anEntryHeldForItsOwnReasonStillNotifiesWhileTheQueueIsHeld() {
    let queue = ResumeSnapshot(
      state: .held, reason: .ask,
      entries: [
        ResumeEntry(microspace: "m", stamp: "a", name: "one", state: .held, reason: .ask),
        ResumeEntry(microspace: "m", stamp: "b", name: "two", state: .held, reason: .cap),
      ])
    let notices = queue.notices(since: nil, now: now, timeZone: melbourne)
    #expect(notices.map(\.kind) == [.queueHeld, .held])
    #expect(notices.last?.text == "two is held: its microspace is full")
  }

  // MARK: The rules the design names

  @Test func pauseIsOffWhileNothingIsQueued() {
    let entries = [
      ResumeEntry(microspace: "m", stamp: "a", state: .starting),
      ResumeEntry(microspace: "m", stamp: "b", state: .held, reason: .cap),
      ResumeEntry(microspace: "m", stamp: "c", state: .skipped),
      ResumeEntry(microspace: "m", stamp: "d", state: .failed, detail: "no"),
    ]
    let queue = ResumeSnapshot(state: .running, entries: entries)
    #expect(!queue.controls.pause)
    #expect(queue.controls.skipAll)
    let queued = ResumeSnapshot(
      state: .running, entries: entries + [ResumeEntry(microspace: "m", stamp: "e", state: .queued)])
    #expect(queued.controls.pause)
  }

  @Test func aRejectedHoldWithoutAResetTimeSaysNoTime() {
    let entry = ResumeEntry(microspace: "m", stamp: "s", state: .held, reason: .rejected)
    let queue = ResumeSnapshot(state: .held, reason: .rejected, entries: [entry])
    #expect(queue.queueNote(now: now, timeZone: melbourne) == "Held until the usage limit resets")
    #expect(
      queue.words(for: entry, now: now, timeZone: melbourne)
        == "Held until the usage limit resets. Start this one or Start all starts it now; Resume now won't.")
  }

  @Test func aResetTimeOfAnotherTypeReadsAsAbsent() {
    let payload = #"{"type":"resume-queue","state":"held","reason":"rejected","resets_at":"soon","entries":[]}"#
    guard case .queue(let snapshot)? = HarnessResumeEvent(payload: payload) else {
      Issue.record("not a snapshot")
      return
    }
    #expect(snapshot.resetsAt == nil)
    #expect(snapshot.reason == .rejected)
    #expect(snapshot.queueNote(now: now, timeZone: melbourne) == "Held until the usage limit resets")
  }

  @Test func aLoadHoldHoldsTheQueueAndStartAllWaitsForTheHeat() {
    let entry = ResumeEntry(microspace: "m", stamp: "s", state: .held, reason: .load)
    let queue = ResumeSnapshot(state: .held, reason: .load, entries: [entry])
    #expect(queue.queueNote(now: now, timeZone: melbourne) == "Held while the machine is busy")
    #expect(queue.controls == ResumeControls(pause: false, resumeNow: false, skipAll: true))
    // Start this one overrides the heat; Start all would only wait, so it is off.
    #expect(!queue.controls.startAll)
    #expect(queue.controls(for: entry) == ResumeEntryControls(skip: true, startNow: true))
    #expect(
      queue.words(for: entry, now: now, timeZone: melbourne)
        == "Held while the machine is busy. Start this one starts it now; Start all waits for it to cool; Resume now won't.")
  }

  // MARK: Start this one and Start all (104536)

  @Test func startAllIsAResumeGoWithAll() {
    #expect(HarnessResumeInput.goAll.payload == #"{"all":true,"type":"resume-go"}"#)
  }

  @Test func startAllIsOnOnlyWhereItWouldChangeSomething() {
    func held(_ reason: ResumeHoldReason, why: ResumeWhy? = nil) -> ResumeSnapshot {
      ResumeSnapshot(entries: [
        ResumeEntry(microspace: "m", stamp: "s", why: why ?? .standing, state: .held, reason: reason)
      ])
    }
    // on: a pause, the ask and rejected holds of the queue, age, crash loop, credit, other, limited
    #expect(ResumeSnapshot(state: .paused, entries: []).controls.startAll)
    #expect(ResumeSnapshot(state: .held, reason: .ask, entries: []).controls.startAll)
    #expect(ResumeSnapshot(state: .held, reason: .rejected, entries: []).controls.startAll)
    for reason in [ResumeHoldReason.age, .crashLoop, .credit, .other] {
      #expect(held(reason).controls.startAll)
    }
    #expect(held(.rejected, why: .limited).controls.startAll)
    // off: the heat, the pacer, the cap, a lock, a linked folder, and a queue with nothing held
    for reason in [ResumeHoldReason.load, .pacer, .cap, .locked, .linkedFolder] {
      #expect(!held(reason).controls.startAll)
    }
    let queued = ResumeEntry(microspace: "m", stamp: "s", state: .queued)
    #expect(!ResumeSnapshot(state: .running, entries: [queued]).controls.startAll)
    // a held row's own `ask` hold (the queue running) is Resume now's, not Start all's
    #expect(!held(.ask).controls.startAll)
  }

  @Test func startThisOneIsOnForEveryQueuedOrHeldRowButALinkedFolder() {
    let queued = ResumeEntry(microspace: "m", stamp: "s", state: .queued)
    let snapshot = ResumeSnapshot(state: .running, entries: [queued])
    #expect(snapshot.controls(for: queued) == ResumeEntryControls(skip: true, startNow: true))
    for reason in [
      ResumeHoldReason.ask, .rejected, .load, .cap, .credit, .age, .crashLoop, .locked, .pacer, .other,
    ] {
      let entry = ResumeEntry(microspace: "m", stamp: "s", state: .held, reason: reason)
      #expect(snapshot.controls(for: entry).startNow)
    }
    let linked = ResumeEntry(microspace: "m", stamp: "s", state: .held, reason: .linkedFolder)
    #expect(!snapshot.controls(for: linked).startNow)
    let starting = ResumeEntry(microspace: "m", stamp: "s", state: .starting)
    #expect(!snapshot.controls(for: starting).startNow)
  }

  @Test func eachHoldNamesTheButtonsThatActOnIt() {
    func words(_ reason: ResumeHoldReason) -> String {
      let entry = ResumeEntry(microspace: "m", stamp: "s", state: .held, reason: reason)
      return ResumeSnapshot(entries: [entry]).words(for: entry, now: now, timeZone: melbourne)
    }
    #expect(words(.age).contains("Start this one or Start all starts it; Resume now won't."))
    #expect(words(.load).contains("Start all waits for it to cool"))
    #expect(words(.pacer).contains("Start all waits for a slot"))
    #expect(words(.locked).contains("Start this one clears it now"))
    #expect(words(.ask).contains("Resume now or Start all starts it"))
    let pacer = ResumeSnapshot(state: .held, reason: .pacer)
    #expect(
      pacer.queueNote(now: now, timeZone: melbourne)
        == "Held until the pacer frees a slot. Start this one starts an agent now.")
  }
}

#if canImport(Observation)
  /// The sent payloads, in order, for a test's `connect(send:)`.
  @MainActor private final class Sent {
    var payloads: [String] = []
  }

  @MainActor @Suite struct ResumeQueueModelTests {
    private func lines() throws -> [(dir: String, wire: String)] { try resumeFixtureLines() }

    private func down() throws -> [String] { try lines().filter { $0.dir == "down" }.map(\.wire) }

    private func connected(_ queue: ResumeQueue) -> Sent {
      let sent = Sent()
      queue.connect { sent.payloads.append($0) }
      return sent
    }

    @Test func startsEmptyWithNoStrip() {
      let queue = ResumeQueue()
      #expect(!queue.hasSnapshot)
      #expect(!queue.showsStrip)
      #expect(queue.notices.isEmpty)
    }

    @Test func receivesSnapshotsAndTellsWhetherItChanged() throws {
      let queue = ResumeQueue()
      let wires = try down()
      #expect(queue.receive(payload: wires[0]))
      #expect(queue.hasSnapshot)
      #expect(!queue.showsStrip)
      #expect(!queue.receive(payload: wires[0]))
      #expect(queue.receive(payload: wires[1]))
      #expect(queue.showsStrip)
      #expect(queue.stripText == "Resuming: 2 running, 3 queued")
      #expect(queue.entries.count == 5)
      // Not a resume frame: not its business.
      #expect(!queue.receive(payload: #"{"type":"reports","runs":[]}"#))
      #expect(!queue.receive(payload: "nonsense"))
      #expect(queue.entries.count == 5)
      // The queue is done: the strip goes.
      #expect(queue.receive(payload: wires[10]))
      #expect(!queue.showsStrip)
    }

    @Test func holdsNoticesOfTheLatestChange() throws {
      let queue = ResumeQueue()
      let wires = try down()
      queue.receive(payload: wires[5])
      #expect(queue.notices.map(\.text) == ["proxy is held: its microspace is full"])
      queue.receive(payload: wires[6])
      #expect(queue.notices.isEmpty)
    }

    @Test func resetForgetsEverything() throws {
      let queue = ResumeQueue()
      queue.receive(payload: try down()[1])
      queue.reset()
      #expect(!queue.hasSnapshot)
      #expect(!queue.showsStrip)
      #expect(queue.notices.isEmpty)
      #expect(queue.receive(payload: try down()[1]))
    }

    @Test func buttonsAreOffUntilConnectedAndSendNothing() throws {
      let queue = ResumeQueue()
      queue.receive(payload: try down()[1])
      #expect(!queue.canPause)
      #expect(!queue.canSkipAll)
      let entry = queue.entries[2]
      #expect(queue.controls(for: entry) == ResumeEntryControls(skip: false, startNow: false))
      queue.pause()
      queue.skip(entry)
      queue.skipAll()
      // Nothing to assert sent; connecting now shows the buttons on, and sends only then.
      let sent = connected(queue)
      #expect(sent.payloads.isEmpty)
      #expect(queue.canPause)
      #expect(queue.canSkipAll)
      #expect(!queue.canResumeNow)
      queue.disconnect()
      #expect(!queue.canPause)
    }

    @Test func theRequestsSendTheFixturesUpLines() throws {
      let queue = ResumeQueue()
      let sent = connected(queue)
      let wires = try down()
      let up = try lines().filter { $0.dir == "up" }.map(\.wire)
      queue.receive(payload: wires[1])
      queue.pause()
      #expect(sent.payloads == [up[0]])
      queue.receive(payload: wires[2])
      #expect(queue.canResumeNow)
      #expect(!queue.canPause)
      queue.pause()
      #expect(sent.payloads.count == 1)
      let maha = try #require(queue.entries.first { $0.name == "maha" })
      queue.skip(maha)
      #expect(sent.payloads == [up[0], up[1]])
      queue.receive(payload: wires[3])
      queue.skip(maha)  // skipped already: not sent
      #expect(sent.payloads.count == 2)
      queue.resumeNow()
      #expect(sent.payloads == [up[0], up[1], up[2]])
      queue.receive(payload: wires[4])
      queue.resumeNow()  // running: not sent
      #expect(sent.payloads.count == 3)
      queue.receive(payload: wires[5])
      let proxy = try #require(queue.entries.first { $0.name == "proxy" })
      queue.start(proxy)
      #expect(sent.payloads == [up[0], up[1], up[2], up[3]])
      queue.receive(payload: wires[7])
      let nano = try #require(queue.entries.first { $0.name == "nano" })
      queue.start(nano)  // held by rejected: a named go starts it (104536)
      #expect(sent.payloads.count == 5)
      queue.skipAll()
      #expect(sent.payloads.count == 6)
      #expect(sent.payloads[5] == up[4])
      queue.receive(payload: wires[8])
      queue.skipAll()  // nothing left to skip
      #expect(sent.payloads.count == 6)
      // The queue is done: an entry a row still holds has left the list, and every button is off.
      queue.receive(payload: wires[10])
      #expect(queue.controls(for: proxy) == ResumeEntryControls(skip: false, startNow: false))
      queue.skip(proxy)
      queue.start(proxy)
      queue.skip(nano)
      #expect(sent.payloads.count == 6)
    }

    @Test func startAllNeedsTheFeatureAConnectionAndSomethingToStart() throws {
      let wires = try down()
      // paused: Start all would do something, but an older harness would do a bare go
      let older = ResumeQueue()
      let olderSent = connected(older)
      older.receive(payload: wires[2])
      #expect(older.snapshot.controls.startAll)
      #expect(!older.canStartAll)
      older.startAll()
      #expect(olderSent.payloads.isEmpty)
      // offered: it sends `resume-go` with `all`, only while it would change something
      let queue = ResumeQueue()
      let sent = Sent()
      queue.connect(goAll: true) { sent.payloads.append($0) }
      queue.receive(payload: wires[1])
      #expect(!queue.canStartAll)  // running: nothing held
      queue.startAll()
      #expect(sent.payloads.isEmpty)
      queue.receive(payload: wires[2])
      #expect(queue.canStartAll)
      queue.startAll()
      #expect(sent.payloads == [#"{"all":true,"type":"resume-go"}"#])
      queue.disconnect()
      #expect(!queue.canStartAll)
    }

    @Test func aRowHoldingAnOldEntryIsJudgedByTheQueuesCurrentOne() throws {
      let queue = ResumeQueue()
      let sent = connected(queue)
      let wires = try down()
      queue.receive(payload: wires[2])
      let maha = try #require(queue.entries.first { $0.name == "maha" })
      #expect(queue.controls(for: maha).skip)
      queue.receive(payload: wires[3])
      // `maha` is still the queued value from the earlier snapshot; the queue has it skipped.
      #expect(queue.controls(for: maha) == ResumeEntryControls(skip: false, startNow: false))
      queue.skip(maha)
      #expect(sent.payloads.isEmpty)
    }
  }
#endif

@Suite struct ResumeQuitQuestionTests {
  @Test func noQuestionWhenNothingIsMidTurn() {
    #expect(ResumeQuitQuestion(midTurn: []) == nil)
  }

  @Test func midTurnStates() {
    #expect(ResumeQuitQuestion.isMidTurn(state: "working"))
    #expect(ResumeQuitQuestion.isMidTurn(state: "approval"))
    #expect(ResumeQuitQuestion.isMidTurn(state: "waiting"))
    #expect(!ResumeQuitQuestion.isMidTurn(state: "idle"))
    #expect(!ResumeQuitQuestion.isMidTurn(state: "paused"))
    #expect(!ResumeQuitQuestion.isMidTurn(state: nil))
  }

  @Test func oneAgent() throws {
    let question = try #require(ResumeQuitQuestion(midTurn: ["maha"], appName: "FXMacroscope"))
    #expect(question.title == "An agent is mid-turn")
    #expect(
      question.message
        == "maha is in the middle of a turn. Quit now, and it resumes when FXMacroscope opens again; or wait for its turn to end (FXMacroscope quits anyway after 5 minutes)."
    )
  }

  @Test func severalAgents() throws {
    let question = try #require(ResumeQuitQuestion(midTurn: ["maha", "nano"], appName: "FXMacroscope"))
    #expect(question.title == "Agents are mid-turn")
    #expect(question.namesText == "maha, nano")
    #expect(question.message.hasPrefix("maha, nano are in the middle of a turn. Quit now, and they resume"))
    #expect(question.message.contains("wait for their turns to end"))
  }

  @Test func longListsAreCut() throws {
    let names = (1...8).map { "agent\($0)" }
    let question = try #require(ResumeQuitQuestion(midTurn: names))
    #expect(question.namesText == "agent1, agent2, agent3, agent4, agent5 and 3 more")
  }

  @Test func theButtonsAndTheLimit() {
    #expect(ResumeQuitQuestion.quitNowTitle == "Quit now")
    #expect(ResumeQuitQuestion.quitWhenTurnsEndTitle == "Quit when their turns end")
    #expect(ResumeQuitQuestion.waitLimit == .seconds(300))
  }
}
