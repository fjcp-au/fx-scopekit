import Foundation
import Testing

@testable import NanoChat


/// The phone's queue of nanoagent audit entries, and the entries it queues (design
/// `docs/audit-trail-nanoagents-design.md` in fx-agents-arch): no harness is needed.
@Suite("Nano audit outbox")
struct NanoAuditOutboxTests {
  /// A clock the tests move.
  final class Clock: @unchecked Sendable {
    var date = Date(timeIntervalSince1970: 1_700_000_000)
    func advance(_ seconds: TimeInterval) { date = date.addingTimeInterval(seconds) }
  }

  private let eleven = TimeZone(secondsFromGMT: 11 * 3600) ?? .current
  private let nano = "c3f1d0a2-6e84-4b1a-8d57-0a9e2f4b6c18"

  /// A file in a fresh directory.
  private func makeFile() -> URL {
    FileManager.default.temporaryDirectory
      .appendingPathComponent("nano-outbox-\(UUID().uuidString)", isDirectory: true)
      .appendingPathComponent("queue.json")
  }

  /// A path nothing can be written to: the queue then lives in memory alone.
  private let nowhere = URL(fileURLWithPath: "/dev/null/queue.json")

  private func cleanUp(_ file: URL) {
    try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
  }

  private func outbox(_ file: URL, _ clock: Clock) -> NanoAuditOutbox {
    NanoAuditOutbox(file: file, now: { clock.date }, timeZone: eleven)
  }

  private func shown(_ answer: Int = 1) -> NanoAuditEntry {
    .shown(nano: nano, answer: answer, bodyBytes: 96)
  }

  // MARK: Numbering and stamps

  @Test func eachEntryTakesTheNextNumberAndThePhonesTimeWithItsOffset() {
    let clock = Clock()
    let box = outbox(nowhere, clock)
    let first = box.record(shown())
    clock.advance(5)
    let second = box.record(shown())
    #expect(first.clientSeq == 1 && second.clientSeq == 2 && box.nextClientSeq == 3)
    #expect(first.clientAt == "2023-11-15 09:13:20+11:00")
    #expect(second.clientAt == "2023-11-15 09:13:25+11:00")
    #expect(box.entries.map(\.clientSeq) == [1, 2])
  }

  @Test func theInstallHasOneClientIDForAsLongAsItsFile() {
    let file = makeFile()
    defer { cleanUp(file) }
    let clock = Clock()
    let first = outbox(file, clock)
    first.record(shown())
    let again = outbox(file, clock)
    #expect(!first.clientID.isEmpty && again.clientID == first.clientID)
    #expect(again.nextClientSeq == 2)
  }

  // MARK: Limits

  @Test func theOldestGoBeyondTheEntryLimit() {
    let box = outbox(nowhere, Clock())
    let took = ContinuousClock().measure {
      for _ in 0..<(NanoAuditOutbox.maxEntries + 100) { box.record(shown()) }
    }
    #expect(box.entries.count == NanoAuditOutbox.maxEntries)
    #expect(box.entries.first?.clientSeq == 101)
    #expect(box.nextClientSeq == NanoAuditOutbox.maxEntries + 101, "the numbers go on")
    // Reading every stamp on every record took minutes; this bound is far above a healthy
    // run and far below that.
    #expect(took < .seconds(30), "recording into a full queue took \(took)")
  }

  @Test func anEntryOlderThanTheAgeLimitGoes() {
    let clock = Clock()
    let box = outbox(nowhere, clock)
    box.record(shown())
    clock.advance(NanoAuditOutbox.maxAge - 60)
    box.record(shown())
    #expect(box.entries.map(\.clientSeq) == [1, 2], "inside the limit")
    clock.advance(120)
    box.record(shown())
    #expect(box.entries.map(\.clientSeq) == [2, 3], "the first is past the limit")
  }

  @Test func theLimitsApplyWhenAFileIsOpenedToo() {
    let file = makeFile()
    defer { cleanUp(file) }
    let clock = Clock()
    outbox(file, clock).record(shown())
    clock.advance(NanoAuditOutbox.maxAge + 1)
    #expect(outbox(file, clock).entries.isEmpty)
  }

  // MARK: Frames

  @Test func aFrameHoldsAtMostFiftyEntriesInOrderAndComesAgainUntilAcknowledged() throws {
    let box = outbox(nowhere, Clock())
    for _ in 0..<120 { box.record(shown()) }
    let first = try #require(box.frame(for: "mac"))
    #expect(first.clientID == box.clientID)
    #expect(first.entries.count == NanoAuditOutbox.frameMax)
    #expect(first.entries.map(\.clientSeq) == Array(1...50))
    #expect(box.frame(for: "mac") == first, "a lost answer sends the same frame again")
    box.acknowledge(pairing: "mac", nanoSeq: 50)
    #expect(try #require(box.frame(for: "mac")).entries.map(\.clientSeq) == Array(51...100))
    box.acknowledge(pairing: "mac", nanoSeq: 120)
    #expect(box.frame(for: "mac") == nil && box.entries.isEmpty)
  }

  @Test func aCursorOnlyGoesUp() {
    let box = outbox(nowhere, Clock())
    for _ in 0..<5 { box.record(shown()) }
    box.acknowledge(pairing: "mac", nanoSeq: 4)
    box.acknowledge(pairing: "mac", nanoSeq: 2)
    #expect(box.cursors["mac"] == 4)
  }

  @Test func theQueueNeverSendsADroppedEntry() {
    let box = outbox(nowhere, Clock())
    box.record(NanoAuditEntry(event: "dropped", nano: nano, answer: 1))
    #expect(box.frame(for: "mac") == nil)
    box.record(shown())
    #expect(box.frame(for: "mac")?.entries.map(\.event) == ["shown"])
  }

  // MARK: Pairings

  /// Gives each pairing its cursor, as a chain carrying `nano_seq` does on attach.
  private func attach(_ box: NanoAuditOutbox, _ pairings: String...) {
    for pairing in pairings { box.acknowledge(pairing: pairing, nanoSeq: 0) }
  }

  @Test func anEntryStaysUntilEveryKnownMacHasIt() {
    let box = outbox(nowhere, Clock())
    attach(box, "home", "work")
    for _ in 0..<3 { box.record(shown()) }
    box.acknowledge(pairing: "home", nanoSeq: 3)
    #expect(box.entries.count == 3, "work has none yet")
    #expect(box.frame(for: "home") == nil)
    #expect(box.frame(for: "work")?.entries.count == 3)
    box.acknowledge(pairing: "work", nanoSeq: 2)
    #expect(box.entries.map(\.clientSeq) == [3])
    box.acknowledge(pairing: "work", nanoSeq: 3)
    #expect(box.entries.isEmpty)
  }

  @Test func aMacThatIsGoneNoLongerHoldsTheQueue() {
    let box = outbox(nowhere, Clock())
    attach(box, "home", "work")
    for _ in 0..<3 { box.record(shown()) }
    box.acknowledge(pairing: "home", nanoSeq: 3)
    box.removePairing("work")
    #expect(box.entries.isEmpty && box.cursors == ["home": 3])
  }

  @Test func settingThePairingsDropsTheOnesNotListed() {
    let box = outbox(nowhere, Clock())
    attach(box, "home", "work")
    for _ in 0..<2 { box.record(shown()) }
    box.acknowledge(pairing: "home", nanoSeq: 2)
    #expect(box.entries.count == 2, "work has had none")
    box.setPairings(["home", "lab"])
    #expect(Set(box.cursors.keys) == ["home"], "listing a pairing gives it no cursor")
    #expect(box.entries.isEmpty, "work is gone, and home has them")
  }

  @Test func aMacOnAnOlderHarnessNeverHoldsTheQueue() {
    let box = outbox(nowhere, Clock())
    box.setPairings(["old", "home"])  // old never sends a chain with nano_seq
    for _ in 0..<3 { box.record(shown()) }
    box.acknowledge(pairing: "home", nanoSeq: 3)
    #expect(box.entries.isEmpty && box.cursors == ["home": 3])
  }

  @Test func withNoMacKnownNothingIsDroppedButByTheLimits() {
    let box = outbox(nowhere, Clock())
    box.setPairings([])
    for _ in 0..<3 { box.record(shown()) }
    #expect(box.entries.count == 3)
  }

  @Test func aMacNotSeenBeforeStartsAtTheBeginningAndHoldsNothingYet() {
    let box = outbox(nowhere, Clock())
    for _ in 0..<3 { box.record(shown()) }
    #expect(box.frame(for: "new")?.entries.count == 3)
    #expect(box.cursors["new"] == nil, "a cursor comes with its first nano_seq")
    box.acknowledge(pairing: "other", nanoSeq: 3)
    #expect(box.entries.isEmpty)
  }

  // MARK: The counter on attach

  @Test func attachRaisesTheCounterToWhatTheMacHasWritten() {
    let box = outbox(nowhere, Clock())
    box.record(shown())
    box.acknowledge(pairing: "mac", nanoSeq: 40)
    #expect(box.nextClientSeq == 41)
    #expect(box.record(shown()).clientSeq == 41)
  }

  @Test func aCounterRestoredFromABackupDoesNotNumberBelowWhatAMacHas() throws {
    let file = makeFile()
    defer { cleanUp(file) }
    let clock = Clock()
    let box = outbox(file, clock)
    attach(box, "mac")
    for _ in 0..<3 { box.record(shown()) }
    let backup = try Data(contentsOf: file)
    for _ in 0..<4 { box.record(shown()) }  // the Mac gets seqs 4 to 7, then the phone is restored
    try backup.write(to: file)
    let restored = outbox(file, clock)
    #expect(restored.nextClientSeq == 4, "the old counter, as the backup had it")
    restored.acknowledge(pairing: "mac", nanoSeq: 7)
    #expect(restored.nextClientSeq == 8)
    #expect(restored.record(shown()).clientSeq == 8, "so the Mac will not skip it as written")
    #expect(restored.frame(for: "mac")?.entries.map(\.clientSeq) == [8])
  }

  // MARK: After a refusal

  @Test func aRefusedPairingWaitsAMinuteThenSendsTheSameFrame() throws {
    let clock = Clock()
    let box = outbox(nowhere, clock)
    for _ in 0..<2 { box.record(shown()) }
    let frame = try #require(box.frame(for: "mac"))
    box.refused(pairing: "mac", detail: Self.rateCap)
    #expect(box.frame(for: "mac") == nil && !box.hasEntries(for: "mac"))
    clock.advance(NanoAuditOutbox.resendDelay - 1)
    #expect(box.frame(for: "mac") == nil)
    clock.advance(2)
    #expect(box.frame(for: "mac") == frame)
  }

  @Test func theWaitIsForThatPairingAlone() {
    let box = outbox(nowhere, Clock())
    box.record(shown())
    box.refused(pairing: "home", detail: Self.rateCap)
    #expect(box.frame(for: "home") == nil && box.frame(for: "work") != nil)
  }

  @Test func anAnswerEndsTheWait() {
    let box = outbox(nowhere, Clock())
    for _ in 0..<2 { box.record(shown()) }
    box.refused(pairing: "mac", detail: Self.rateCap)
    box.acknowledge(pairing: "mac", nanoSeq: 1)
    #expect(box.frame(for: "mac")?.entries.map(\.clientSeq) == [2])
  }

  @Test func aHarnessThatCantWriteIsWaitedForAndNothingIsSkipped() {
    let box = outbox(nowhere, Clock())
    for _ in 0..<4 { box.record(shown()) }
    for _ in 0..<6 {
      _ = box.frame(for: "mac")
      box.refused(pairing: "mac", detail: Self.writeFailure)
    }
    #expect(box.frame(for: "mac") == nil, "it waits")
    #expect(box.skipped(for: "mac").isEmpty, "and skips nothing, however often it fails")
  }

  @Test func aWordingWeDontKnowWaitsRatherThanSkipping() {
    #expect(NanoAuditRefusal(detail: "") == .wait)
    #expect(NanoAuditRefusal(detail: "entry 3 is malformed in a way a newer harness words") == .wait)
  }

  @Test func theHarnessWordsAreToldApart() {
    // maha's two refusals of its own (`audit/nano.rs`), and fx-microprotocol's shape errors.
    #expect(NanoAuditRefusal(detail: Self.rateCap) == .wait)
    #expect(NanoAuditRefusal(detail: Self.writeFailure) == .wait)
    for detail in [
      Self.shape, "event is not one of prompt, answer, tool-call, asked, ended or shown",
      "client_seq starts at 1", "an entry needs a nano, the conversation's id",
      "client_at is not a date-time with an offset", "mode is not one of chat, repo or car",
      "a tool-call needs a tool", "a push question needs an ask",
      "a push question's end needs an ask",
      "a push question's outcome is not one of allowed, cancelled, stopped, dismissed or replaced",
      "client_seq does not rise along the frame", "an audit-nano carries at most 50 entries",
    ] {
      #expect(NanoAuditRefusal(detail: detail) == .shape, "\(detail)")
    }
  }

  @Test func aVersionMismatchWaitsBecauseHalvingCannotFixIt() {
    // These fail every entry, so waiting loses nothing and skipping would lose them all.
    #expect(NanoAuditRefusal(detail: "client_id is not a UUID") == .wait)
    #expect(NanoAuditRefusal(detail: "can't read the entries: missing field `event`") == .wait)
  }

  /// Collects the skips the outbox reports.
  final class Skips: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [(String, Int, String)] = []
    func add(_ pairing: String, _ entry: NanoAuditEntry, _ detail: String) {
      lock.lock()
      defer { lock.unlock() }
      seen.append((pairing, entry.clientSeq, detail))
    }
    var all: [(String, Int, String)] {
      lock.lock()
      defer { lock.unlock() }
      return seen
    }
  }

  @Test func aSkipIsReportedSoTheAppCanLogIt() {
    let skips = Skips()
    let box = NanoAuditOutbox(
      file: nowhere, now: { Date() }, timeZone: eleven,
      onSkip: { skips.add($0, $1, $2) })
    box.record(shown())
    #expect(box.frame(for: "mac") != nil)
    box.refused(pairing: "mac", detail: Self.shape)
    let seen = skips.all
    #expect(seen.count == 1 && seen[0].0 == "mac" && seen[0].1 == 1 && seen[0].2 == Self.shape)
  }

  // MARK: A frame the harness can't take

  /// The two details maha writes itself (`macroharness-sessions`, `audit/nano.rs`).
  private static let rateCap = "over the cap of 300 nanoagent entries a minute"
  private static let writeFailure = "can't write the audit log: No space left on device (os error 28)"
  private static let shape = "an answer's outcome is not one of done, cut-off, stopped or failed"

  /// Plays a harness that refuses a frame whole when it holds the entry `bad`, and writes any
  /// other: the seqs it wrote, in the order it got them.
  private func play(_ box: NanoAuditOutbox, bad: Int, frames: Int = 40) -> [Int] {
    var written: [Int] = []
    for _ in 0..<frames {
      guard let frame = box.frame(for: "mac") else { break }
      let seqs = frame.entries.map(\.clientSeq)
      if seqs.contains(bad) {
        box.refused(pairing: "mac", detail: Self.shape)
      } else {
        written += seqs
        box.acknowledge(pairing: "mac", nanoSeq: seqs.last ?? 0)
      }
    }
    return written
  }

  @Test func oneBadEntryDoesNotHoldTheRestOfItsFrame() {
    let box = outbox(nowhere, Clock())
    attach(box, "mac")
    for _ in 0..<50 { box.record(shown()) }
    #expect(play(box, bad: 17) == Array(1...50).filter { $0 != 17 })
    #expect(box.skipped(for: "mac").isEmpty, "forgotten once the entry is gone")
    #expect(box.frame(for: "mac") == nil, "nothing is left to send")
  }

  @Test func theBadEntryStaysInTheQueueForOtherMacs() {
    let box = outbox(nowhere, Clock())
    attach(box, "mac", "other")
    for _ in 0..<4 { box.record(shown()) }
    _ = play(box, bad: 3)
    #expect(box.entries.map(\.clientSeq) == [1, 2, 3, 4], "other has had none")
    #expect(box.skipped(for: "mac") == [3])
    #expect(box.frame(for: "other")?.entries.map(\.clientSeq) == [1, 2, 3, 4])
  }

  @Test func aFrameOfOneRefusedEntryIsSkippedAndTheNextOneGoes() {
    let box = outbox(nowhere, Clock())
    for _ in 0..<3 { box.record(shown()) }
    box.acknowledge(pairing: "mac", nanoSeq: 1)
    #expect(box.frame(for: "mac")?.entries.map(\.clientSeq) == [2, 3])
    box.refused(pairing: "mac", detail: Self.shape)
    #expect(box.frame(for: "mac")?.entries.map(\.clientSeq) == [2], "halved")
    box.refused(pairing: "mac", detail: Self.shape)
    #expect(box.skipped(for: "mac") == [2])
    #expect(box.frame(for: "mac")?.entries.map(\.clientSeq) == [3])
  }

  // MARK: The file

  @Test func theQueueSurvivesARelaunchWithItsCursors() {
    let file = makeFile()
    defer { cleanUp(file) }
    let clock = Clock()
    let box = outbox(file, clock)
    attach(box, "home", "work")
    for _ in 0..<4 { box.record(shown()) }
    box.acknowledge(pairing: "home", nanoSeq: 3)
    let again = outbox(file, clock)
    #expect(again.clientID == box.clientID && again.entries == box.entries)
    #expect(again.cursors == ["home": 3, "work": 0] && again.nextClientSeq == 5)
  }

  @Test func aFileThatDoesntReadStartsAFreshQueue() throws {
    let file = makeFile()
    defer { cleanUp(file) }
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("not json".utf8).write(to: file)
    let box = outbox(file, Clock())
    #expect(box.entries.isEmpty && box.nextClientSeq == 1 && !box.clientID.isEmpty)
    box.record(shown())
    #expect(outbox(file, Clock()).clientID == box.clientID, "and the fresh one is saved")
  }

  @Test func aFileWithANonsenseCounterStartsAFreshQueue() throws {
    let file = makeFile()
    defer { cleanUp(file) }
    let clock = Clock()
    let box = outbox(file, clock)
    box.record(shown())
    let text = try String(contentsOf: file, encoding: .utf8)
    try text.replacingOccurrences(of: "\"nextClientSeq\":2", with: "\"nextClientSeq\":0")
      .write(to: file, atomically: true, encoding: .utf8)
    #expect(outbox(file, clock).clientID != box.clientID)
  }

  // MARK: What an entry carries

  @Test func aTitleIsThereOnlyWhenTheHumanNamedTheConversation() {
    let named = NanoAuditEntry.prompt(
      nano: nano, answer: 1, title: "Trip planning", provider: "openai", model: "gpt-5.1",
      mode: .chat, bytes: 80)
    #expect(named.fields["title"] == .string("Trip planning"))
    for title in [nil, "", "   "] as [String?] {
      let entry = NanoAuditEntry.prompt(
        nano: nano, answer: 1, title: title, provider: "openai", model: "gpt-5.1", mode: .chat,
        bytes: 80)
      #expect(entry.fields["title"] == nil)
    }
  }

  @Test func aPromptCarriesSizesAndNamesButNeverItsText() {
    let entry = NanoAuditEntry.prompt(
      nano: nano, answer: 2, provider: "anthropic", model: "claude-sonnet-5", repo: "fx-notes",
      mode: .repo, bytes: 212, retry: true)
    let object = entry.object
    #expect(
      Set(object.keys) == [
        "event", "client_seq", "client_at", "nano", "answer", "provider", "model", "repo", "mode",
        "bytes", "retry",
      ])
    #expect(object["event"] as? String == "prompt" && object["bytes"] as? Int == 212)
    #expect(object["mode"] as? String == "repo" && object["retry"] as? Bool == true)
  }

  @Test func textIsCappedAtTheLimit() {
    let long = String(repeating: "x", count: 500)
    let title = NanoAuditEntry.prompt(
      nano: nano, answer: 1, title: long, provider: "p", model: "m", mode: .chat, bytes: 1)
    #expect(title.fields["title"] == .string(String(repeating: "x", count: NanoAuditEntry.textMax)))
    let failed = NanoAuditEntry.answered(
      nano: nano, answer: 1, outcome: .failed, why: long, bytes: 0, ms: 1)
    #expect(failed.fields["why"] == .string(String(repeating: "x", count: 120)))
    let commit = NanoAuditEntry.toolCall(
      nano: nano, answer: 1, tool: "git_commit", message: long, ok: true)
    #expect(commit.fields["message"] == .string(String(repeating: "x", count: 120)))
    let ask = NanoAuditEntry.asked(nano: nano, answer: 1, ask: "a1", repo: "r", message: long)
    #expect(ask.fields["message"] == .string(String(repeating: "x", count: 120)))
  }

  @Test func anAnswerKeepsItsOutcomeAndLeavesOutWhatIsNotThere() {
    let done = NanoAuditEntry.answered(
      nano: nano, answer: 1, outcome: .cutOff, bytes: 640, toolCalls: 3, inputTokens: 10,
      outputTokens: 20, ms: 38000)
    #expect(done.fields["outcome"] == .string("cut-off"))
    #expect(done.fields["input_tokens"] == .int(10) && done.fields["why"] == nil)
    let bare = NanoAuditEntry.answered(nano: nano, answer: 1, outcome: .done, bytes: -5, ms: -1)
    #expect(bare.fields["input_tokens"] == nil && bare.fields["output_tokens"] == nil)
    #expect(bare.fields["bytes"] == .int(0) && bare.fields["ms"] == .int(0), "never negative")
  }

  @Test func theOtherEventsHaveTheirOwnWordsAndFields() {
    #expect(NanoAuditEntry.shown(nano: nano, answer: 1, bodyBytes: 96).event == "shown")
    let ended = NanoAuditEntry.ended(
      nano: nano, answer: 1, ask: "a1", outcome: .replaced, waitedMs: 8200)
    #expect(ended.event == "ended" && ended.fields["outcome"] == .string("replaced"))
    #expect(ended.fields["waited_ms"] == .int(8200))
    let call = NanoAuditEntry.toolCall(
      nano: nano, answer: 1, tool: "write_file", path: "docs/plan.md", bytes: 960, ok: true,
      waiting: false)
    #expect(call.event == "tool-call" && call.fields["waiting"] == nil)
    #expect(call.fields["path"] == .string("docs/plan.md"))
  }

  @Test func anEntryRoundTripsThroughTheFile() throws {
    let entry = NanoAuditEntry.toolCall(
      nano: nano, answer: 1, tool: "git_commit", message: "Add the plan", ok: true, waiting: true)
    let data = try JSONEncoder().encode(entry)
    #expect(try JSONDecoder().decode(NanoAuditEntry.self, from: data) == entry)
  }
}
