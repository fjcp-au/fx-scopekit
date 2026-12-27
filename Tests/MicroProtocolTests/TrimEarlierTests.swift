import Foundation
import MicroProtocol
import Testing

/// `MicaTranscript.trimEarlier(to:)` (6.17.0): a pane that has been hidden a while lets go of
/// its earlier rows.
@MainActor
struct TrimEarlierTests {
  private static let stamp = "2026-11-07-101010+1100"

  private func live(_ count: Int, maxEntries: Int = 300) -> MicaTranscript {
    let t = MicaTranscript()
    t.started()
    t.maxEntries = maxEntries
    for index in 1...count { t.note("row \(index)") }
    return t
  }

  @Test func theOldestRowsGoAndTheNewestStay() {
    let t = live(10)
    #expect(t.trimEarlier(to: 4) == 6)
    #expect(t.entries.map(\.content) == (7...10).map { .status("row \($0)") })
  }

  @Test func aTrimBelowTheCountLeavesItAlone() {
    let t = live(5)
    #expect(t.trimEarlier(to: 5) == 0)
    #expect(t.trimEarlier(to: 50) == 0)
    #expect(t.entries.count == 5)
  }

  @Test func oneRowAlwaysStays() {
    let t = live(5)
    #expect(t.trimEarlier(to: 0) == 4)
    #expect(t.entries.map(\.content) == [.status("row 5")])
    #expect(t.trimEarlier(to: -3) == 0)
  }

  @Test func theCountStaysWithinTheCapOverManyUpdates() {
    let t = live(1, maxEntries: 20)
    for index in 2...500 {
      t.note("row \(index)")
      #expect(t.entries.count <= 20)
      if index % 50 == 0 {
        t.trimEarlier(to: 5)
        #expect(t.entries.count <= 5)
      }
    }
    #expect(t.entries.last?.content == .status("row 500"))
  }

  @Test func aTrimDropsThePrependedRowsFirstAndTheCapShrinksWithThem() {
    let t = MicaTranscript()
    t.started()
    t.maxEntries = 4
    for message: MicaMessage in [
      .hello(
        protocolVersion: 2, version: "1.70.0",
        features: [MicaFeature.replayRequests, MicaFeature.liveEntries]),
      .historyBegin(conversation: Self.stamp, reason: .start),
      .history(MicaRecordEntry(seq: 5, at: "t", body: .user(text: "five"))),
      .historyDone(omitted: 4),
      .title(activity: .idle),
      .prompt(percent: 1, provider: "p", conversation: "c"),
    ] {
      t.apply(.message(message))
    }
    _ = t.requestEarlier()
    t.apply(.message(.historyBegin(conversation: Self.stamp, reason: .more)))
    for seq in 1...4 {
      t.apply(.message(.history(MicaRecordEntry(seq: seq, at: "t", body: .user(text: "\(seq)")))))
    }
    t.apply(.message(.historyDone(omitted: 0)))
    let before = t.entries.count
    #expect(before > t.maxEntries, "the prepended rows sit above the cap")
    t.trimEarlier(to: 2)
    #expect(t.entries.count == 3, "two rows, and the note that says the rest can be fetched")
    #expect(t.earlierOmitted == 4, "the four records the trim dropped")
    #expect(t.canLoadEarlier)
    for index in 1...20 {
      t.note("live \(index)")
      let rows = t.entries.count - (t.omittedNoteID == nil ? 0 : 1)
      #expect(rows <= t.maxEntries, "the room for the prepended rows went with them")
    }
  }

  // MARK: What a trim drops can be fetched again

  private func entry(_ seq: Int, _ text: String, context: String? = nil) -> MicaRecordEntry {
    MicaRecordEntry(
      seq: seq, at: "2026-11-26T08:\(String(format: "%02d", seq)):00+08:00",
      body: .user(text: text), context: context)
  }

  /// A running agent whose start replay holds `entries`, with `omitted` before them.
  private func replayed(
    _ entries: [MicaRecordEntry], omitted: Int = 0, maxEntries: Int = 300,
    noticeBefore: String? = nil
  ) -> MicaTranscript {
    let t = MicaTranscript()
    t.started()
    t.maxEntries = maxEntries
    var messages: [MicaMessage] = [
      .hello(
        protocolVersion: 2, version: "1.70.0",
        features: [MicaFeature.replayRequests, MicaFeature.liveEntries]),
    ]
    if let noticeBefore {
      messages.append(
        .notice(text: noticeBefore, voice: .harness, blankAfter: false, separate: true))
    }
    messages.append(.historyBegin(conversation: Self.stamp, reason: .start))
    messages += entries.map { MicaMessage.history($0) }
    messages += [
      .historyDone(omitted: omitted),
      .title(activity: .idle),
      .prompt(percent: 1, provider: "p", conversation: "c"),
    ]
    for message in messages { t.apply(.message(message)) }
    return t
  }

  private func more(_ t: MicaTranscript, _ entries: [MicaRecordEntry], omitted: Int) {
    t.apply(.message(.historyBegin(conversation: Self.stamp, reason: .more)))
    for entry in entries { t.apply(.message(.history(entry))) }
    t.apply(.message(.historyDone(omitted: omitted)))
  }

  private func submissions(_ t: MicaTranscript) -> [String] {
    t.entries.compactMap { if case .submission(let text) = $0.content { text } else { nil } }
  }

  private func noteText(_ t: MicaTranscript) -> String? {
    guard let id = t.omittedNoteID, let row = t.entries.first(where: { $0.id == id }),
      case .status(let text) = row.content
    else { return nil }
    return text
  }

  @Test func aTrimLeavesTheDroppedRecordsToBeFetchedAgain() {
    let t = replayed([entry(5, "u5"), entry(6, "u6"), entry(7, "u7"), entry(8, "u8")], omitted: 4)
    #expect(t.earlierOmitted == 4)
    #expect(t.trimEarlier(to: 2) == 3, "the note stays; three rows went")
    #expect(submissions(t) == ["u8"])
    #expect(t.earlierOmitted == 7, "the four before, and the three dropped")
    #expect(t.entries.first?.id == t.omittedNoteID)
    #expect(noteText(t) == MicaReplay.omittedNote(7))
    #expect(t.requestEarlier() == .replayMore(before: 8, conversation: Self.stamp))
    more(t, [entry(5, "u5"), entry(6, "u6"), entry(7, "u7")], omitted: 4)
    #expect(submissions(t) == ["u5", "u6", "u7", "u8"], "no gap, no duplicate")
    #expect(t.earlierOmitted == 4)
    #expect(noteText(t) == MicaReplay.omittedNote(4))
  }

  @Test func aNoticeBeforeTheReplayDoesNotStrandTheNote() {
    // the note does not sit first, as the notice came before the replay drew it
    let t = replayed(
      [entry(5, "u5"), entry(6, "u6"), entry(7, "u7"), entry(8, "u8")], omitted: 4,
      noticeBefore: "early notice")
    #expect(t.omittedNoteID != nil)
    #expect(t.trimEarlier(to: 2) >= 3)
    let notes = t.entries.filter { $0.id == t.omittedNoteID }
    #expect(notes.count == 1, "one note")
    #expect(t.entries.first?.id == t.omittedNoteID, "first")
    #expect(submissions(t) == ["u8"])
    #expect(t.earlierOmitted == 7)
    #expect(noteText(t) == MicaReplay.omittedNote(7), "the figure is current")
    #expect(t.requestEarlier() == .replayMore(before: 8, conversation: Self.stamp))
  }

  @Test func aNoticeBeforeTheReplayDoesNotKeepAStaleNoteWhenEveryRowGoes() {
    let t = replayed([entry(5, "u5")], omitted: 4, noticeBefore: "early notice")
    #expect(t.omittedNoteID != nil)
    _ = t.trimEarlier(to: 1)
    #expect(t.omittedNoteID == nil)
    #expect(noteText(t) == nil)
    #expect(!t.entries.contains { $0.content == .status(MicaReplay.omittedNote(4)) })
    #expect(t.earlierOmitted == 0)
    #expect(t.requestEarlier() == nil)
  }

  @Test func aTrimCutsAtARecordBoundary() {
    // the second record draws two rows: its text and its `[resumed: …]` note
    let t = replayed([
      entry(5, "u5"), entry(6, "u6", context: "[resumed: back]"), entry(7, "u7"),
    ])
    #expect(t.entries.count == 5, "three records, four rows, and the replay's end")
    #expect(t.trimEarlier(to: 3) == 3, "u5, u6 and its note go together")
    #expect(submissions(t) == ["u7"])
    #expect(t.earlierOmitted == 2)
    #expect(t.requestEarlier() == .replayMore(before: 7, conversation: Self.stamp))
  }

  @Test func aTrimOfEveryReplayedRowOffersNothing() {
    let t = replayed([entry(5, "u5")], omitted: 4)
    #expect(t.trimEarlier(to: 1) == 2, "the row and the note")
    #expect(t.omittedNoteID == nil)
    #expect(t.earlierOmitted == 0, "the replay's end line has no record to ask before")
    #expect(!t.canLoadEarlier)
  }

  @Test func theCapTrimsAtARecordBoundaryToo() {
    let t = replayed([entry(1, "u1"), entry(2, "u2"), entry(3, "u3")])
    t.maxEntries = 3
    t.note("live")
    #expect(submissions(t) == ["u3"])
    #expect(t.earlierOmitted == 2)
    #expect(t.canLoadEarlier)
    #expect(noteText(t) == MicaReplay.omittedNote(2))
  }

  @Test func aReplayLargerThanTheCapIsTrimmedWithItsEarlierEntriesOffered() {
    let t = replayed((1...4).map { entry($0, "u\($0)") }, maxEntries: 3)
    #expect(submissions(t) == ["u3", "u4"])
    #expect(t.earlierOmitted == 2)
    #expect(noteText(t) == MicaReplay.omittedNote(2))
    #expect(t.requestEarlier() == .replayMore(before: 3, conversation: Self.stamp))
  }

  @Test func aCapTrimWaitsForARequestForEarlierRows() {
    let t = replayed([entry(5, "u5"), entry(6, "u6")], omitted: 4)
    t.maxEntries = 3
    #expect(t.requestEarlier() != nil)
    for index in 1...4 { t.note("live \(index)") }
    #expect(submissions(t) == ["u5", "u6"], "the rows the request asks before stay")
    more(t, [entry(4, "u4")], omitted: 3)
    #expect(submissions(t) == ["u4", "u5", "u6"], "the fetched row lands above them, no gap")
  }

  /// A transcript that replayed one row and was told four earlier ones are omitted.
  private func replayedWithEarlier() -> MicaTranscript {
    let t = MicaTranscript()
    t.started()
    for message: MicaMessage in [
      .hello(
        protocolVersion: 2, version: "1.70.0",
        features: [MicaFeature.replayRequests, MicaFeature.liveEntries]),
      .historyBegin(conversation: Self.stamp, reason: .start),
      .history(MicaRecordEntry(seq: 5, at: "t", body: .user(text: "five"))),
      .historyDone(omitted: 4),
      .title(activity: .idle),
      .prompt(percent: 1, provider: "p", conversation: "c"),
    ] {
      t.apply(.message(message))
    }
    for index in 1...6 { t.note("row \(index)") }
    return t
  }

  /// Show Earlier's rows land above the rows shown, so a trim between the request and its
  /// replay would leave a gap: it waits.
  @Test func aTrimWaitsForARequestForEarlierRows() {
    let t = replayedWithEarlier()
    let before = t.entries.count
    #expect(t.requestEarlier() != nil)
    #expect(t.trimEarlier(to: 2) == 0, "the request is on its way")
    t.apply(.message(.historyBegin(conversation: Self.stamp, reason: .more)))
    t.apply(.message(.history(MicaRecordEntry(seq: 4, at: "t", body: .user(text: "four")))))
    #expect(t.trimEarlier(to: 2) == 0, "its replay is arriving")
    #expect(t.entries.count == before)
    t.apply(.message(.historyDone(omitted: 3)))
    let drawn = t.entries.count
    #expect(drawn > before, "the earlier rows are drawn")
    #expect(t.trimEarlier(to: 2) == drawn - 2, "then the trim goes ahead")
    #expect(t.earlierOmitted == 0)
  }

  /// The memory a trim exists to free: a dropped row's running call's live output goes with it.
  @Test func aDroppedRowsLiveOutputAndCallGoWithIt() throws {
    let t = MicaTranscript()
    t.started()
    t.apply(
      .message(.toolBanner(name: "RUN SHELL", args: "make", attention: .plain, tool: "run-shell", call: "c1")))
    let row = try #require(t.entries.last?.id)
    t.apply(.message(.toolOutput(call: "c1", stream: .stdout, text: String(repeating: "x\n", count: 50))))
    #expect(t.liveOutput(forEntry: row) != nil)
    for index in 1...5 { t.note("row \(index)") }
    t.trimEarlier(to: 2)
    #expect(t.liveOutput(forEntry: row) == nil)
    #expect(t.liveOutput.isEmpty)
    t.apply(.message(.toolOutput(call: "c1", stream: .stdout, text: "late\n")))
    #expect(t.liveOutput.isEmpty, "the call's row is gone, so its output has nowhere to go")
  }

  @Test func theOmittedNoteGoesWhenItsRowDoes() {
    let t = replayedWithEarlier()
    #expect(t.omittedNoteID != nil)
    t.trimEarlier(to: 1)
    #expect(t.omittedNoteID == nil, "no replayed row is left to ask before")
    #expect(t.earlierOmitted == 0)
  }

  @Test func theKeptRowsKeepTheirSideTables() throws {
    let t = MicaTranscript()
    t.started()
    for index in 1...6 { t.note("row \(index)") }
    let ids = t.entries.map(\.id)
    #expect(Set(ids).count == ids.count)
    t.trimEarlier(to: 3)
    #expect(t.entries.map(\.id) == Array(ids.suffix(3)), "ids are not renumbered")
    t.note("after")
    #expect(Set(t.entries.map(\.id)).count == t.entries.count, "a new row's id is still unique")
  }
}
