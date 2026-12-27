import Foundation
import Testing

@testable import MicroProtocol

/// Showing the tool call an audit entry names (`MicaTranscript.entryID(forCall:)` and
/// `CallReveal`): found where the transcript has it, earlier entries asked for when it
/// doesn't, at most five pages.
@MainActor
struct CallRevealTests {
  private static let stamp = "2026-11-07-101010+1100"

  /// The record time of entry `seq`: a minute apart, so they sort as the entries do.
  private static func at(_ seq: Int) -> String {
    "2026-11-26T08:\(String(format: "%02d", seq)):00+08:00"
  }

  private func user(_ seq: Int) -> MicaRecordEntry {
    MicaRecordEntry(seq: seq, at: Self.at(seq), body: .user(text: "u\(seq)"))
  }

  private func call(_ seq: Int, _ id: String) -> MicaRecordEntry {
    MicaRecordEntry(
      seq: seq, at: Self.at(seq), body: .toolCall(callID: id, tool: "read-file", arguments: [:]))
  }

  /// A running agent whose start replay holds `entries`, with `omitted` before them.
  private func session(_ entries: [MicaRecordEntry], omitted: Int = 0) -> MicaTranscript {
    let t = MicaTranscript()
    t.started()
    var messages: [MicaMessage] = [
      .hello(
        protocolVersion: 2, version: "1.70.0",
        features: [MicaFeature.replayRequests, MicaFeature.liveEntries]),
      .historyBegin(conversation: Self.stamp, reason: .start),
    ]
    messages += entries.map { MicaMessage.history($0) }
    messages += [
      .historyDone(omitted: omitted),
      .title(activity: .idle),
      .prompt(percent: 1, provider: "p", conversation: "c"),
    ]
    for message in messages { t.apply(.message(message)) }
    return t
  }

  /// What the agent answers a request for earlier entries with.
  private func more(_ t: MicaTranscript, _ entries: [MicaRecordEntry], omitted: Int) {
    t.apply(.message(.historyBegin(conversation: Self.stamp, reason: .more)))
    for entry in entries { t.apply(.message(.history(entry))) }
    t.apply(.message(.historyDone(omitted: omitted)))
  }

  private func isTool(_ id: Int?, in t: MicaTranscript) -> Bool {
    guard let id, let entry = t.entries.first(where: { $0.id == id }) else { return false }
    if case .tool = entry.content { return true }
    return false
  }

  // MARK: Found at once

  @Test func aCallFromAReplaysCallRowsIsFound() throws {
    let t = session([user(5), call(6, "toolu_a"), user(7)])
    var reveal = CallReveal(callID: "toolu_a")
    let id = try #require(t.entryID(forCall: "toolu_a"))
    #expect(isTool(id, in: t))
    #expect(reveal.next(in: t) == .found(entryID: id))
    #expect(reveal.pagesRequested == 0)
  }

  @Test func aCallFromALiveBannerIsFound() throws {
    let t = session([user(5)])
    t.apply(.message(.toolBanner(name: "RUN SHELL", args: "x", attention: .plain, call: "toolu_b")))
    var reveal = CallReveal(callID: "toolu_b")
    let id = try #require(t.entryID(forCall: "toolu_b"))
    #expect(isTool(id, in: t))
    #expect(reveal.next(in: t) == .found(entryID: id))
  }

  @Test func aBannerWithoutACallIdIsNotFoundByAnyCall() {
    let t = session([user(5)])
    t.apply(.message(.toolBanner(name: "RUN SHELL", args: "x", attention: .plain)))
    #expect(t.entryID(forCall: "toolu_b") == nil)
  }

  // MARK: Earlier entries

  @Test func anOlderCallIsLoadedForAndThenFound() throws {
    let t = session([user(5), user(6)], omitted: 4)
    var reveal = CallReveal(callID: "toolu_old")
    let step = reveal.next(in: t)
    guard case .loadEarlier(let input) = step else {
      Issue.record("expected a load, got \(step)")
      return
    }
    #expect(input == .replayMore(before: 5, conversation: Self.stamp))
    #expect(reveal.pagesRequested == 1)
    #expect(t.isLoadingEarlier)
    more(t, [user(3), call(4, "toolu_old")], omitted: 2)
    let id = try #require(t.entryID(forCall: "toolu_old"))
    #expect(isTool(id, in: t))
    #expect(reveal.next(in: t) == .found(entryID: id))
  }

  @Test func aPausedFolderAgentStillLoadsEarlierEntries() throws {
    let t = session([user(5)], omitted: 4)
    t.apply(.message(.title(activity: .away)))
    #expect(!t.isAsleep)
    var reveal = CallReveal(callID: "toolu_old")
    guard case .loadEarlier = reveal.next(in: t) else {
      Issue.record("a paused agent's MICA still answers")
      return
    }
    more(t, [call(4, "toolu_old")], omitted: 3)
    #expect(reveal.next(in: t) == .found(entryID: try #require(t.entryID(forCall: "toolu_old"))))
  }

  @Test func aCallWhoseRowWasTrimmedIsLoadedForAndFoundAgain() throws {
    let t = session([user(5), call(6, "toolu_a"), user(7), user(8)], omitted: 4)
    #expect(t.entryID(forCall: "toolu_a") != nil)
    #expect(t.trimEarlier(to: 2) > 0)
    #expect(t.entryID(forCall: "toolu_a") == nil, "what a row kept goes with it")
    var reveal = CallReveal(callID: "toolu_a")
    let step = reveal.next(in: t)
    guard case .loadEarlier(let input) = step else {
      Issue.record("a trim leaves its records to be fetched again, got \(step)")
      return
    }
    #expect(input == .replayMore(before: 8, conversation: Self.stamp))
    more(t, [user(5), call(6, "toolu_a"), user(7)], omitted: 4)
    let id = try #require(t.entryID(forCall: "toolu_a"))
    #expect(isTool(id, in: t))
    #expect(reveal.next(in: t) == .found(entryID: id))
  }

  @Test func aCallWhoseRowWentWithEveryReplayedRowIsUnreachable() throws {
    let t = session([user(5), call(6, "toolu_a")], omitted: 4)
    t.note("live 1")
    t.note("live 2")
    #expect(t.trimEarlier(to: 2) > 0)
    #expect(t.entryID(forCall: "toolu_a") == nil)
    var reveal = CallReveal(callID: "toolu_a")
    #expect(reveal.next(in: t) == .unreachable, "no replayed row is left to ask before")
  }

  // MARK: Waiting

  @Test func aLoadOnItsWayMakesItWaitWithoutCountingAPage() throws {
    let t = session([user(5), user(6)], omitted: 4)
    #expect(t.requestEarlier() != nil, "the reader scrolled to the top")
    var reveal = CallReveal(callID: "toolu_old")
    #expect(reveal.next(in: t) == .wait)
    #expect(reveal.pagesRequested == 0)
    t.apply(.message(.historyBegin(conversation: Self.stamp, reason: .more)))
    #expect(reveal.next(in: t) == .wait, "the replay is arriving")
    t.apply(.message(.history(call(4, "toolu_old"))))
    t.apply(.message(.historyDone(omitted: 3)))
    #expect(reveal.next(in: t) == .found(entryID: try #require(t.entryID(forCall: "toolu_old"))))
  }

  @Test func aTranscriptNotYetFilledWaits() {
    let t = MicaTranscript()
    t.started()
    var reveal = CallReveal(callID: "toolu_a")
    #expect(reveal.next(in: t) == .wait)
  }

  // MARK: Unreachable

  @Test func nothingBeforeTheOldestRowIsUnreachable() {
    let t = session([user(1), user(2)])
    var reveal = CallReveal(callID: "toolu_old")
    #expect(reveal.next(in: t) == .unreachable)
    #expect(reveal.pagesRequested == 0)
  }

  @Test func aFileAgentAsleepIsUnreachable() {
    let t = session([user(5)], omitted: 4)
    t.asleep()
    var reveal = CallReveal(callID: "toolu_old")
    #expect(reveal.next(in: t) == .unreachable)
  }

  @Test func anAgentThatEndedIsUnreachable() {
    let t = session([user(5)], omitted: 4)
    t.apply(.exited(0))
    var reveal = CallReveal(callID: "toolu_old")
    #expect(reveal.next(in: t) == .unreachable)
  }

  @Test func aRunningAgentWithNoEntriesYetWaits() {
    let t = MicaTranscript()
    t.started()
    var reveal = CallReveal(callID: "toolu_old")
    #expect(reveal.next(in: t) == .wait, "its replay is still to come")
  }

  @Test func anAgentNotRunningWithNoEntriesIsUnreachable() {
    let t = MicaTranscript()
    var reveal = CallReveal(callID: "toolu_old")
    #expect(reveal.next(in: t) == .unreachable, "nothing is on its way: waiting would never end")
    #expect(reveal.pagesRequested == 0)
  }

  @Test func fivePagesAndNotThereIsUnreachable() {
    let t = session([user(55)], omitted: 54)
    var reveal = CallReveal(callID: "toolu_old")
    var oldest = 55
    for page in 1...CallReveal.maxPages {
      guard case .loadEarlier = reveal.next(in: t) else {
        Issue.record("page \(page) should load")
        return
      }
      #expect(reveal.pagesRequested == page)
      oldest -= 1
      more(t, [user(oldest)], omitted: oldest - 1)
      #expect(t.canLoadEarlier, "there is still more to load")
    }
    #expect(reveal.next(in: t) == .unreachable)
    #expect(reveal.pagesRequested == CallReveal.maxPages)
  }

  @Test func theFiveLimitIsTheMaxPagesConstant() {
    #expect(CallReveal.maxPages == 5)
  }
}
