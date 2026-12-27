import Foundation
import Testing

import MacsSharedCore
@testable import MicroProtocol

/// MICA's `net` field (fx-microharness b35f239): decoded from the wire and the record,
/// and attached to its call's tool row by `call`, never by position, live and replayed.
@MainActor
struct NetworkActivityTests {
  private static let rule =
    #"{ action = \"allow\", op = \"network\", host = \"uploads.github.com\", port = 443 }"#

  // The wire

  @Test func aNoticeAndAnActivityEventCarryTheirReport() throws {
    let notice = try #require(
      MicaMessage(
        line: #"{"type":"notice","text":"net: DENIED uploads.github.com:443","voice":"harness","#
          + #""blank_after":false,"severity":"warning","net":{"call":"toolu_01G","verdict":"denied","#
          + #""host":"uploads.github.com","port":443,"rule":""# + Self.rule + #""}}"#))
    guard case .notice(_, _, _, _, let severity, let net?) = notice else {
      Issue.record("not a notice with net: \(notice)")
      return
    }
    #expect(severity == .warning)
    #expect(net.call == "toolu_01G")
    #expect(net.verdict == .denied)
    #expect(net.rule?.hasPrefix("{ action = \"allow\"") == true)

    let event = try #require(
      MicaMessage(
        line: #"{"type":"activity-event","text":"net: allowed crates.io:443 × 12","#
          + #""net":{"call":"toolu_01H","verdict":"allowed","host":"crates.io","port":443,"count":12}}"#))
    #expect(
      event
        == .activityEvent(
          text: "net: allowed crates.io:443 × 12",
          net: NetReport(call: "toolu_01H", verdict: .allowed, host: "crates.io", port: 443, count: 12)))
  }

  @Test func anOlderLineHasNoReport() {
    #expect(
      MicaMessage(line: #"{"type":"notice","text":"[net: allowed a.com:443]","voice":"harness","blank_after":false}"#)
        == .notice(text: "[net: allowed a.com:443]", voice: .harness, blankAfter: false, separate: false))
    #expect(
      MicaMessage(line: #"{"type":"activity-event","text":"x","net":{"host":"a.com"}}"#)
        == .activityEvent(text: "x"), "a net with no verdict is no report")
  }

  @Test func theCatalogsReportsDecode() throws {
    let reports = try WireTests.fixtureLines().filter(\.isOutbound).compactMap {
      line -> NetReport? in
      switch (line.wire as? [String: Any]).flatMap(MicaMessage.init(object:)) {
      case .notice(_, _, _, _, _, let net?)?: net
      case .activityEvent(_, _, let net?)?: net
      default: nil
      }
    }
    #expect(reports.contains { $0.verdict == .fatal && $0.unsandboxed && $0.call == nil })
    #expect(reports.contains { $0.count == 12 && $0.host == "crates.io" })
  }

  // The replay

  private func call(_ seq: Int, _ id: String, tool: String = "run-shell") -> MicaRecordEntry {
    MicaRecordEntry(
      seq: seq, at: "", body: .toolCall(callID: id, tool: tool, arguments: ["command": .string("x")]))
  }

  private func report(
    _ seq: Int, _ call: String?, _ verdict: NetReport.Verdict = .allowed, host: String = "a.com",
    count: Int? = nil, rule: String? = nil
  ) -> MicaRecordEntry {
    let net = NetReport(call: call, verdict: verdict, host: host, port: 443, rule: rule, count: count)
    let text = "[net: \(verdict == .allowed ? "allowed" : "DENIED") \(host):443"
      + (count.map { " × \($0)" } ?? "") + "]"
    return MicaRecordEntry(seq: seq, at: "", body: .notice(text: text, voice: .harness), net: net)
  }

  private func replay(_ entries: [MicaRecordEntry]) -> ([MicaTranscript.Content], MicaReplay.Extras) {
    var rows: [MicaTranscript.Content] = []
    var extras = MicaReplay.Extras()
    for entry in entries { MicaReplay.draw(entry, into: &rows, extras: &extras) }
    MicaReplay.finish(&rows, extras: &extras)
    return (rows, extras)
  }

  /// The claude core records a call's reports before its `tool_call`: they wait for the
  /// row, and draw no notices of their own.
  @Test func reportsBeforeTheirCallAttachToItsRow() {
    let (rows, extras) = replay([
      report(1, "c2", host: "b.com"),
      call(2, "c1"),
      report(3, "c1"), report(4, "c1", count: 7),
      call(5, "c2"),
      report(6, "c1", host: "late.com"),
    ])
    #expect(rows.count == 2)
    #expect(rows.allSatisfy { if case .tool = $0 { true } else { false } })
    #expect(extras.network[0]?.summary == "Network: a.com × 7, late.com")
    #expect(extras.network[1]?.summary == "Network: b.com")
    #expect(extras.pendingNet.isEmpty)
  }

  /// A report whose call never got a row (before the cap) is the notice it was, folded
  /// like any run; one with no `call` is drawn as today.
  @Test func reportsWithNoRowAreDrawnAsToday() {
    let (rows, extras) = replay([
      report(1, "gone"), report(2, "gone", count: 3), call(3, "c1"), report(4, nil, host: "core.com"),
    ])
    #expect(
      rows.dropFirst()
        == [.notice("[net: allowed core.com:443]", .harness), .notice("[net: allowed a.com:443 × 3]", .harness)])
    #expect(extras.network.isEmpty)
  }

  @Test func aRefusalKeepsItsRule() {
    let (_, extras) = replay([call(1, "c1"), report(2, "c1", .denied, host: "uploads.github.com", rule: "R")])
    #expect(extras.network[0]?.problems.first?.rule == "R")
    #expect(extras.network[0]?.summary == nil)
  }

  @Test func routineRateLimitNoticesDrawNothing() {
    let (rows, _) = replay([
      MicaRecordEntry(seq: 1, at: "", body: .notice(text: "[rate limit: allowed_warning (seven_day)]", voice: .harness)),
      MicaRecordEntry(seq: 2, at: "", body: .notice(text: "[rate limit: rejected (five_hour)]", voice: .harness)),
    ])
    #expect(rows == [.notice("[rate limit: rejected (five_hour)]", .harness)])
  }

  /// The record keeps the field; an older one reads as before.
  @Test func theRecordedNoticeKeepsItsReport() throws {
    let entry = try #require(
      MicaRecordEntry(
        object: [
          "kind": "notice", "seq": 3, "at": "", "text": "[net: allowed a.com:443]", "voice": "harness",
          "net": ["call": "c1", "verdict": "allowed", "host": "a.com", "port": 443],
        ]))
    #expect(entry.net == NetReport(call: "c1", verdict: .allowed, host: "a.com", port: 443))
    let older = try #require(
      MicaRecordEntry(object: ["kind": "notice", "seq": 3, "at": "", "text": "x", "voice": "harness"]))
    #expect(older.net == nil)
  }

  // Live

  private func banner(_ call: String, unsandboxed: Bool = false) -> MicaMessage {
    .toolBanner(name: "RUN SHELL", args: "x", attention: unsandboxed ? .stop : .plain, call: call)
  }

  private func liveNotice(_ net: NetReport, _ text: String = "[net: allowed a.com:443]") -> MicaMessage {
    .notice(text: text, voice: .harness, blankAfter: false, separate: false, net: net)
  }

  private func liveEvent(_ net: NetReport) -> MicaMessage {
    .activityEvent(text: "net: allowed a.com:443", net: net)
  }

  @Test func liveReportsAttachToTheirCallsRow() throws {
    let t = MicaTranscript()
    t.started()
    let early = NetReport(call: "c2", verdict: .allowed, host: "b.com", port: 443)
    let first = NetReport(call: "c1", verdict: .allowed, host: "a.com", port: 443)
    var counted = first
    counted.count = 4
    for message in [
      banner("c1"), liveNotice(first), liveEvent(first), liveNotice(counted), liveEvent(counted),
      liveNotice(early), banner("c2"),
    ] {
      t.apply(.message(message))
    }
    #expect(t.entries.count == 2, "no notice rows, and no log lines from the events")
    let c1 = t.entries[0]
    #expect(t.network(forEntry: c1.id)?.summary == "Network: a.com × 4")
    if case .tool(_, _, _, let log, _) = c1.content { #expect(log.isEmpty) }
    #expect(t.network(forEntry: t.entries[1].id)?.summary == "Network: b.com")
    t.clear()
    #expect(t.network.isEmpty)
  }

  /// A report still waiting at the prompt never got its row: it is drawn as the notice.
  @Test func aReportStillWaitingAtThePromptIsDrawn() {
    let t = MicaTranscript()
    t.started()
    t.apply(.message(liveNotice(NetReport(call: "nowhere", verdict: .allowed, host: "a.com", port: 443))))
    #expect(t.entries.isEmpty)
    t.apply(.message(.prompt(percent: 0, provider: "", conversation: "")))
    #expect(t.entries.map(\.content).contains(.notice("[net: allowed a.com:443]", .harness)))
  }

  @Test func aLiveReportWithNoCallIsDrawnAsToday() {
    let t = MicaTranscript()
    t.started()
    let core = NetReport(verdict: .allowed, host: "a.com", port: 443)
    t.apply(.message(liveNotice(core)))
    t.apply(
      .message(
        .notice(
          text: "[rate limit: allowed (five_hour)]", voice: .harness, blankAfter: false, separate: false)))
    #expect(t.entries.map(\.content) == [.notice("[net: allowed a.com:443]", .harness)])
  }
}
