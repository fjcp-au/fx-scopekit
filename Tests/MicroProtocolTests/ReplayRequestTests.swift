import Foundation
import MicroProtocol
import Testing

/// fx-microprotocol 1.70.0 in the transcript: bracketed replays (a request clears, `more`
/// prepends), live entries drawing the human's submission, and the requests it writes.
@MainActor
struct ReplayRequestTests {
  private static let stamp = "2026-11-07-101010+1100"

  private func user(_ seq: Int, _ text: String) -> MicaRecordEntry {
    MicaRecordEntry(seq: seq, at: "t", body: .user(text: text))
  }

  private func answer(_ seq: Int, _ text: String) -> MicaRecordEntry {
    MicaRecordEntry(seq: seq, at: "t", body: .assistant(text: text, calls: 0))
  }

  /// A MICA with both features, its start replay capped: entries 5 and 6 shown, 4 before.
  private func session() -> MicaTranscript {
    let t = MicaTranscript()
    t.started()
    for message: MicaMessage in [
      .hello(
        protocolVersion: 2, version: "1.70.0",
        features: [MicaFeature.replayRequests, MicaFeature.liveEntries]),
      .notice(text: "[WARNING: startup]", voice: .harness, blankAfter: false, separate: true),
      .historyBegin(conversation: Self.stamp, reason: .start),
      .history(user(5, "five")), .history(answer(6, "six")),
      .historyDone(omitted: 4),
      .title(activity: .idle),
      .prompt(percent: 1, provider: "p", conversation: "c"),
    ] {
      t.apply(.message(message))
    }
    return t
  }

  @Test func aStartReplayKeepsWhatCameBeforeIt() {
    let t = session()
    #expect(
      t.entries.map(\.content) == [
        .notice("[WARNING: startup]", .harness),
        .status(MicaReplay.omittedNote(4)), .submission("five"), .answer("six"), .historyEnd,
      ])
    #expect(t.earlierOmitted == 4)
  }

  @Test func aRequestedReplayReplacesEverything() {
    let t = session()
    t.note("a note of the pane's own")
    for message: MicaMessage in [
      .historyBegin(conversation: Self.stamp, reason: .request, tag: "w1"),
      .history(user(6, "six")), .historyDone(omitted: 5),
    ] {
      t.apply(.message(message))
    }
    #expect(
      t.entries.map(\.content) == [
        .status(MicaReplay.omittedNote(5)), .submission("six"), .historyEnd,
      ])
    #expect(t.gate == .prompt, "a replay re-sends no gate, so the open one stays")
  }

  @Test func moreGoesAboveEverythingInPlaceOfTheNote() throws {
    let t = session()
    let request = try #require(t.requestEarlier(count: 2))
    #expect(request == .replayMore(before: 5, count: 2, conversation: Self.stamp))
    #expect(t.isLoadingEarlier)
    #expect(t.requestEarlier() == nil, "one at a time")
    for message: MicaMessage in [
      .historyBegin(conversation: Self.stamp, reason: .more),
      .history(user(3, "three")), .history(answer(4, "four")), .historyDone(omitted: 2),
    ] {
      t.apply(.message(message))
    }
    #expect(
      t.entries.map(\.content) == [
        .status(MicaReplay.omittedNote(2)), .submission("three"), .answer("four"),
        .notice("[WARNING: startup]", .harness), .submission("five"), .answer("six"),
        .historyEnd,
      ])
    #expect(!t.isLoadingEarlier)
    #expect(t.earlierOmitted == 2)
    #expect(t.requestEarlier() == .replayMore(before: 3, conversation: Self.stamp))
    t.apply(.message(.historyBegin(conversation: Self.stamp, reason: .more)))
    t.apply(.message(.history(user(1, "one"))))
    t.apply(.message(.history(answer(2, "two"))))
    t.apply(.message(.historyDone(omitted: 0)))
    #expect(t.entries.first?.content == .submission("one"), "the segment's start: no note")
    #expect(t.earlierOmitted == 0)
    #expect(t.requestEarlier() == nil)
    let ids = t.entries.map(\.id)
    #expect(Set(ids).count == ids.count, "every row keeps a unique id")
  }

  /// Show Earlier reaching back to a compaction: its row keeps its summary.
  @Test func anEarlierCompactionKeepsItsSummary() throws {
    let t = session()
    for message: MicaMessage in [
      .historyBegin(conversation: Self.stamp, reason: .more),
      .history(
        MicaRecordEntry(
          seq: 3, at: "",
          body: .compaction(summary: "The story so far", core: "micro", kept: 0, preTokens: 9, postTokens: 2))),
      .history(user(4, "four")), .historyDone(omitted: 2),
    ] {
      t.apply(.message(message))
    }
    let row = try #require(t.entries.first { $0.content == .notice("Earlier conversation summarised · 9 → 2 tokens", .harness) })
    #expect(t.compaction(forEntry: row.id)?.summary == "The story so far")
    #expect(t.compactions.count == 1)
  }

  @Test func prependedRowsSurviveTheCap() {
    let t = session()
    t.maxEntries = 6
    _ = t.requestEarlier()
    t.apply(.message(.historyBegin(conversation: Self.stamp, reason: .more)))
    for seq in 1...4 { t.apply(.message(.history(user(seq, "\(seq)")))) }
    t.apply(.message(.historyDone(omitted: 0)))
    #expect(t.entries.count == 8, "the old note goes, four rows come")
    t.apply(.message(.answer(text: "live")))
    #expect(t.entries.first?.content == .submission("1"), "the cap counts the prepended rows")
  }

  @Test func scrollingOffEveryReplayedRowStopsMore() {
    let t = session()
    t.maxEntries = 2
    t.apply(.message(.answer(text: "live")))
    #expect(t.earlierOmitted == 0, "no replayed row is left to ask before")
    #expect(t.omittedNoteID == nil)
    #expect(t.requestEarlier() == nil)
  }

  @Test func scrollingOffTheOldestRowsLeavesThemToBeFetchedAgain() {
    let t = session()
    t.maxEntries = 3
    t.apply(.message(.answer(text: "live")))
    #expect(t.entries.map(\.content).contains(.submission("five")) == false)
    #expect(t.earlierOmitted == 5, "the four before, and the one dropped")
    #expect(t.requestEarlier() == .replayMore(before: 6, conversation: Self.stamp))
  }

  /// Every MICA since 1.70 answers them, so the feature isn't checked.
  @Test func requestsEvenWithoutTheFeature() {
    let t = MicaTranscript()
    t.started()
    t.apply(.message(.hello(protocolVersion: 2, version: "1.68.0", features: [])))
    t.apply(.message(.history(user(5, "five"))))
    t.apply(.message(.historyDone(omitted: 4)))
    #expect(t.earlierOmitted == 4)
    #expect(t.requestEarlier() != nil)
  }

  /// A sent message shows at once (scki-5, item 153645); the harness's echo claims that row,
  /// so one message is one row, not two.
  @Test func aLiveSubmissionShowsAtOnceAndItsEchoClaimsTheRow() {
    let t = session()
    #expect(t.submit("hello") == .line("hello"))
    #expect(t.entries.contains { $0.content == .submission("hello") }, "shown at once")
    t.apply(
      .message(.entry(user(7, "hello\n\n[session: fx-microharness v1.70.0]\n[cwd: $/]"))))
    #expect(t.entries.last?.content == .submission("hello"))
    #expect(
      t.entries.filter { $0.content == .submission("hello") }.count == 1, "the echo adds no row")
  }

  @Test func aSlashCommandIsStillEchoed() {
    let t = session()
    #expect(t.submit("/provider glm") == .line("/provider glm"))
    #expect(t.entries.last?.content == .submission("/provider glm"))
  }

  @Test func anotherWatchersSharedRunDrawsFromItsEntry() {
    let t = session()
    let run = MicaRecordEntry(
      seq: 8, at: "t", body: .shell(command: "ls", output: "a\n", code: 0, shared: true))
    t.apply(.message(.entry(run)))
    #expect(t.entries.last?.content == .shell(command: "ls", shared: true, output: "a\n", code: 0))
    t.apply(.message(.entry(run)))
    #expect(
      t.entries.filter { if case .shell = $0.content { true } else { false } }.count == 1,
      "a run already shown is not drawn again")
  }

  @Test func aGateResolvedElsewhereCloses() {
    let t = session()
    t.gateResolved("approve")
    #expect(t.gate == .prompt, "another gate's resolution leaves this one open")
    t.gateResolved("prompt")
    #expect(t.gate == nil)
  }

  @Test func theRequestsAreWrittenAsTheCatalogHasThem() {
    #expect(MicaInput.replay().wireLine == #"{"type":"replay"}"#)
    #expect(MicaInput.replay(tag: "w").wireLine == #"{"tag":"w","type":"replay"}"#)
    #expect(
      MicaInput.replayMore(before: 15, count: 4, conversation: "c", tag: "s").wireLine
        == #"{"before":15,"conversation":"c","count":4,"tag":"s","type":"replay-more"}"#)
    #expect(!MicaInput.replay().isGateReply)
    #expect(MicaInput.line("x").isGateReply)
  }
}

/// Through a harness: a refused input, and a gate another watcher answered.
@MainActor
struct HarnessWatcherTests {
  private func atPrompt() -> MicaTranscript {
    let t = MicaTranscript()
    t.started()
    t.apply(.message(.prompt(percent: 1, provider: "p", conversation: "c")))
    return t
  }

  @Test func aRefusedLineSaysSoAndComesBack() throws {
    let t = atPrompt()
    let input = try #require(t.submit("hello"))
    t.refused(input, message: "not at a prompt")
    #expect(t.entries.last?.content == .status("Not sent: not at a prompt."))
    #expect(t.returnedText?.text == "hello")
    let first = try #require(t.returnedText?.id)
    t.refused(.line("hello"), message: "again")
    #expect(t.returnedText?.id == first + 1, "the same text twice is two returns")
  }

  @Test func aRefusedEmptyLineOrQuitReturnsNothing() {
    let t = atPrompt()
    t.refused(.line(""), message: "x")
    t.refused(.quit, message: "y")
    #expect(t.returnedText == nil)
  }

  @Test func aGateAnsweredElsewhereClosesHere() {
    let t = atPrompt()
    t.gateResolved("approve")
    #expect(t.gate == .prompt, "another gate's answer leaves this one open")
    t.gateResolved("prompt")
    #expect(t.gate == nil)
  }
}
