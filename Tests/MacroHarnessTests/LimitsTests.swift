import Foundation
import MacsSharedCore
import Testing

@testable import MacroHarness

/// Usage limits in the harness's summaries and its resume queue (fx-microprotocol 6.6.0,
/// `docs/limits.md`; fixture `docs/fixtures/resume-limited.jsonl`, copied as
/// `Fixtures/resume-limited.jsonl`).
@Suite struct LimitsHarnessTests {
  private let perth = TimeZone(identifier: "Australia/Perth")!
  /// 2026-11-26 14:10 in Perth; the window resets at 18:20.
  private let now = Date(timeIntervalSince1970: 1_795_673_400)
  private let reset = Date(timeIntervalSince1970: 1_795_688_400)

  // MARK: The summary

  @Test func aLimitedSummaryReadsItsLimit() {
    let summary = HarnessSessionSummary(object: [
      "state": "limited", "activity": "idle",
      "limit": ["kind": "window", "resets_at": 1_795_688_400, "topup": true],
    ])
    #expect(summary.isLimited)
    #expect(summary.limit == LimitStatus(kind: .window, resetsAt: reset, topup: true))
    #expect(summary.limitStatus?.words(now: now, timeZone: perth) == "Limited · until 18:20")
    #expect(SessionStatusKind(harnessState: summary.state, activity: summary.activity) == .limited)
  }

  @Test func creditHasNoResetAndANewerKindReadsAsOther() {
    let credit = HarnessSessionSummary(object: ["state": "limited", "limit": ["kind": "credit"]])
    #expect(credit.limit == LimitStatus(kind: .credit))
    #expect(credit.limitStatus?.words(timeZone: perth) == "Limited · out of credit")
    let odd = HarnessSessionSummary(object: ["state": "limited", "limit": ["kind": "tokens"]])
    #expect(odd.limit?.kind == .other)
  }

  @Test func theLimitedStateAloneStillSaysLimited() {
    let summary = HarnessSessionSummary(object: ["state": "limited"])
    #expect(summary.limit == nil)
    #expect(summary.limitStatus == LimitStatus(kind: .other))
    #expect(summary.limitStatus?.words(timeZone: perth) == "Limited")
  }

  @Test func aSummaryNotLimitedHasNoLimit() {
    for state in ["idle", "working", "approval", nil] {
      let summary = HarnessSessionSummary(object: state.map { ["state": $0] } ?? [:])
      #expect(!summary.isLimited && summary.limit == nil && summary.limitStatus == nil)
    }
    // a limit under an approval (the cold gate on the lift): the object still reads
    let gate = HarnessSessionSummary(object: ["state": "approval", "limit": ["kind": "credit"]])
    #expect(!gate.isLimited && gate.limit?.kind == .credit)
  }

  @Test func aWrongTypedLimitIsAbsentNotAFailure() {
    let summary = HarnessSessionSummary(object: [
      "state": "idle", "title": "t", "limit": "window",
    ])
    #expect(summary.limit == nil && summary.title == "t")
    let fields = HarnessSessionSummary(object: [
      "state": "limited", "limit": ["kind": 7, "resets_at": "soon", "topup": "yes"],
    ])
    #expect(fields.limit == LimitStatus(kind: .other))
  }

  @Test func aFileAgentsLimitIsItsAgentSummarys() {
    let awake = HarnessSessionSummary(object: [
      "agent": "awake", "state": "idle",
      "agent_summary": ["state": "limited", "limit": ["kind": "credit"]],
    ])
    #expect(awake.limit == nil && !awake.isLimited, "the view's own is never limited")
    #expect(awake.agentLimitStatus == LimitStatus(kind: .credit))
    let asleep = HarnessSessionSummary(object: ["agent": "asleep", "state": "idle"])
    #expect(asleep.agentLimitStatus == nil)
    let plain = HarnessSessionSummary(object: ["state": "limited", "limit": ["kind": "window"]])
    #expect(plain.agentLimitStatus?.kind == .window)
  }

  // MARK: The resume queue

  private func fixtureSnapshots() throws -> [ResumeSnapshot] {
    let url = try #require(
      Bundle.module.url(
        forResource: "resume-limited", withExtension: "jsonl", subdirectory: "Fixtures"))
    return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").compactMap { line in
      let object = try #require(
        JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
      guard object["dir"] as? String == "down" else { return nil }
      let wire = try #require(object["wire"])
      let data = try JSONSerialization.data(
        withJSONObject: wire, options: [.sortedKeys, .withoutEscapingSlashes])
      return ResumeSnapshot(payload: String(decoding: data, as: UTF8.self))
    }
  }

  @Test func theLimitedFixtureDecodes() throws {
    let snapshots = try fixtureSnapshots()
    #expect(snapshots.count == 3)
    let first = snapshots[0]
    #expect(first.state == .running)
    let comms = try #require(first.entries.first { $0.name == "comms" })
    #expect(comms.why == .limited && comms.state == .held && comms.reason == .rejected)
    #expect(comms.resetsAt == 1_795_688_400)
    let opus = try #require(first.entries.first { $0.name == "opus-helper" })
    #expect(opus.why == .limited && opus.state == .held && opus.reason == .credit)
    #expect(opus.resetsAt == nil)
    let after = snapshots[1]
    #expect(try #require(after.entries.first { $0.name == "opus-helper" }).state == .starting)
  }

  @Test func aLimitedEntryHasTryNowEvenForAWindow() throws {
    let first = try fixtureSnapshots()[0]
    let comms = try #require(first.entries.first { $0.name == "comms" })
    let opus = try #require(first.entries.first { $0.name == "opus-helper" })
    #expect(first.controls(for: comms) == ResumeEntryControls(skip: true, startNow: true))
    #expect(first.controls(for: opus) == ResumeEntryControls(skip: true, startNow: true))
    #expect(ResumeEntryControls.startTitle(for: comms) == "Try now")
    #expect(ResumeEntryControls.startTitle(for: ResumeEntry(microspace: "a", stamp: "s")) == "Start this one")
  }

  @Test func aLimitedEntryHeldTurnsOnTheQueuesResumeNowToo() throws {
    // a bare `resume-go` is Try now for every limited entry, though the queue is running
    let first = try fixtureSnapshots()[0]
    #expect(first.state == .running)
    #expect(first.controls.resumeNow)
    // once the only held one starts, nothing is limited and held
    let comms = ResumeEntry(microspace: "a", stamp: "s", why: .limited, state: .starting)
    #expect(!ResumeSnapshot(entries: [comms]).controls.resumeNow)
    // an ordinary running queue with an entry held for a cap keeps it off
    let capped = ResumeEntry(microspace: "a", stamp: "s", state: .held, reason: .cap)
    #expect(!ResumeSnapshot(entries: [capped]).controls.resumeNow)
  }

  @Test func aQueueHeldWindowOffersAStartForAnOrdinaryEntryToo() {
    let entry = ResumeEntry(microspace: "a", stamp: "s", state: .held, reason: .rejected)
    let snapshot = ResumeSnapshot(state: .held, reason: .rejected, entries: [entry])
    // a named go starts it, whatever the queue is held for (104536)
    #expect(snapshot.controls(for: entry) == ResumeEntryControls(skip: true, startNow: true))
  }

  @Test func theWordsSayWhenAWindowLiftsAndThatCreditNeedsATopUp() throws {
    let first = try fixtureSnapshots()[0]
    let comms = try #require(first.entries.first { $0.name == "comms" })
    let opus = try #require(first.entries.first { $0.name == "opus-helper" })
    #expect(
      first.words(for: comms, now: now, timeZone: perth)
        == "Held until the usage limit (anthropic2) resets, at 18:20. Try now or Start all tries it now, if a top-up lifted it.")
    #expect(
      first.words(for: opus, now: now, timeZone: perth)
        == "Held: out of credit. It doesn't lift by itself: top up, then Try now or Start all tries it.")
    #expect(ResumeHoldReason.credit.shortWords == "it is out of credit")
    #expect(ResumeHoldReason.credit.canStartAlone)
    #expect(!ResumeHoldReason.credit.clearedByResumeNow)
  }

  @Test func anEntryWithoutItsOwnResetUsesTheQueuesWords() {
    let entry = ResumeEntry(
      microspace: "a", stamp: "s", why: .limited, state: .held, reason: .rejected)
    let snapshot = ResumeSnapshot(
      state: .running, resetsAt: 1_795_688_400, entries: [entry])
    #expect(snapshot.words(for: entry, now: now, timeZone: perth).contains("at 18:20"))
  }

  @Test func aWhyOrReasonFromALaterHarnessReadsAsOtherNotAFailure() throws {
    let payload = #"{"type":"resume-queue","state":"running","entries":[{"microspace":"a","stamp":"s","why":"sulking","state":"held","reason":"mood","resets_at":"never"}]}"#
    let snapshot = try #require(ResumeSnapshot(payload: payload))
    let entry = try #require(snapshot.entries.first)
    #expect(entry.why == .other && entry.reason == .other && entry.resetsAt == nil)
  }
}
