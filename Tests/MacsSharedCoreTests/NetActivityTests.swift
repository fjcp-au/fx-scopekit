import Foundation
import Testing

@testable import MacsSharedCore

@Suite struct NetActivityTests {
  private static let rule =
    #"{ action = "allow", op = "network", host = "github.com", port = 443 }"#

  private func allowed(_ host: String, port: Int = 443, count: Int? = nil) -> NetReport {
    NetReport(call: "c1", verdict: .allowed, host: host, port: port, count: count)
  }

  @Test func aReportDecodesFromItsObject() throws {
    let object: [String: Any] = [
      "call": "toolu_01G", "verdict": "denied", "host": "uploads.github.com", "port": 443,
      "rule": Self.rule, "reason": "denied by the sandbox network rules", "unsandboxed": true,
    ]
    let report = try #require(NetReport(object: object))
    #expect(report.call == "toolu_01G")
    #expect(report.verdict == .denied)
    #expect(report.endpoint == "uploads.github.com:443")
    #expect(report.shortHost == "uploads.github.com", "443 goes without saying")
    #expect(report.unsandboxed)
    #expect(report.rule == Self.rule)
    #expect(report.count == nil)
  }

  @Test func absentAndEmptyFieldsReadAsNil() throws {
    #expect(NetReport(object: ["host": "a.com"]) == nil, "no verdict, no report")
    let fatal = try #require(
      NetReport(object: ["verdict": "fatal", "call": "", "reason": "the session proxy stopped"]))
    #expect(fatal.call == nil)
    #expect(fatal.host == nil)
    #expect(!fatal.unsandboxed)
    #expect(NetReport(object: ["verdict": "throttled"])?.verdict == .other("throttled"))
    #expect(NetReport(object: ["verdict": "allowed", "port": 8080, "host": "x"])?.shortHost == "x:8080")
  }

  /// A count line is the run's total, the first report included: 1 then × 7 is 7.
  @Test func aCountLineSetsItsRunsTotal() {
    let network = CallNetwork([
      allowed("api.github.com"), allowed("api.github.com", count: 7), allowed("uploads.github.com"),
    ])
    #expect(network.runs.map(\.total) == [7, 1])
    #expect(network.summary == "Network: api.github.com × 7, uploads.github.com")
  }

  /// The same host in two runs (another host between) adds up in the quiet line.
  @Test func theQuietLineAddsAHostsRuns() {
    let network = CallNetwork([
      allowed("a.com"), allowed("a.com", count: 3), allowed("b.com"), allowed("a.com"),
    ])
    #expect(network.summary == "Network: a.com × 4, b.com")
    #expect(network.lines(rowUnsandboxed: false) == [
      "allowed a.com:443 × 3", "allowed b.com:443", "allowed a.com:443",
    ])
  }

  @Test func aCallThatReachedNothingHasNoQuietLine() {
    let denied = NetReport(call: "c1", verdict: .denied, host: "github.com", port: 443, rule: Self.rule)
    let network = CallNetwork([denied])
    #expect(network.summary == nil)
    #expect(network.problems == [
      CallNetwork.Problem(
        text: "Refused github.com:443 — not in the sandbox's network rules", rule: Self.rule, total: 1)
    ])
  }

  /// Each refusal is one row, its warning, never also a plain line (backlog
  /// `20261112205003-macs-isos-network-view-shows`, 13 Nov): the open line lists the
  /// allowed reports only, and a call that reached nothing has no line to open.
  @Test func aRefusalIsExactlyOneRow() {
    let denied = NetReport(call: "c1", verdict: .denied, host: "uploads.github.com", port: 443)
    let fatal = NetReport(call: "c1", verdict: .fatal, reason: "the session proxy stopped")
    let mixed = CallNetwork([allowed("api.github.com"), denied, fatal])
    #expect(mixed.lines(rowUnsandboxed: false) == ["allowed api.github.com:443"])
    #expect(mixed.problems.count == 2)
    let refusalOnly = CallNetwork([denied])
    #expect(refusalOnly.summary == nil, "no quiet line")
    #expect(refusalOnly.lines(rowUnsandboxed: false).isEmpty)
    #expect(refusalOnly.problems.map(\.text) == ["Refused uploads.github.com:443 — denied by the proxy"])
  }

  @Test func eachKindOfProblemHasItsWords() {
    let network = CallNetwork([
      NetReport(verdict: .denied, host: "a.com", port: 443, reason: "a deny rule matched"),
      NetReport(verdict: .denied, host: "b.com", port: 80),
      NetReport(verdict: .fatal, reason: "the session proxy stopped"),
      NetReport(verdict: .other("throttled"), reason: "slow down"),
      allowed("c.com"),
    ])
    #expect(network.problems.map(\.text) == [
      "Refused a.com:443 — a deny rule matched", "Refused b.com:80 — denied by the proxy",
      "Network proxy failed: the session proxy stopped", "Network proxy: throttled — slow down",
    ])
    #expect(network.problems.allSatisfy { $0.rule == nil }, "Copy Rule greyed out for each")
  }

  @Test func theProxysWarningVerdictIsAProblem() throws {
    let report = try #require(
      NetReport(object: ["verdict": "warning", "host": "a.com", "port": 8080, "reason": "slow"]))
    #expect(report.verdict == .warning)
    #expect(CallNetwork([report]).problems.map(\.text) == ["Network proxy warning (a.com:8080) — slow"])
    let bare = CallNetwork([NetReport(verdict: .warning, reason: "careful")])
    #expect(bare.problems.map(\.text) == ["Network proxy warning — careful"])
  }

  /// The same refusal twice in one call is one warning with its total.
  @Test func aRepeatedRefusalIsOneWarning() {
    let denied = NetReport(call: "c1", verdict: .denied, host: "github.com", port: 443, rule: Self.rule)
    var counted = denied
    counted.count = 3
    let network = CallNetwork([denied, counted, allowed("a.com"), denied])
    #expect(network.problems.count == 1)
    #expect(network.problems.first?.total == 4)
  }

  /// `(unsandboxed)` per line only when the row doesn't already say so.
  @Test func theUnsandboxedMarkIsNotRepeated() {
    let network = CallNetwork([
      NetReport(call: "c1", verdict: .allowed, host: "a.com", port: 443, unsandboxed: true)
    ])
    #expect(network.lines(rowUnsandboxed: false) == ["allowed a.com:443 (unsandboxed)"])
    #expect(network.lines(rowUnsandboxed: true) == ["allowed a.com:443"])
  }

  @Test func routineRateLimitNoticesAreLeftToTheGauge() {
    // fx-microclaude's words: `[rate limit: <status> (<type>)]`
    #expect(RateLimitNotice.isRoutine("[rate limit: allowed (five_hour)]"))
    #expect(RateLimitNotice.isRoutine("[rate limit: allowed_warning (seven_day)]"))
    #expect(!RateLimitNotice.isRoutine("[rate limit: rejected (five_hour)]"))
    #expect(!RateLimitNotice.isRoutine("[net: allowed a.com:443]"))
  }
}

/// fx-microprotocol 7.6.0's web reads: a `reported` verdict, and a `denied` whose reason is a cap.
@Suite struct WebReadNetReportTests {
  private func problems(_ report: NetReport) -> [String] {
    CallNetwork([report]).problems.map(\.text)
  }

  @Test func aReportedReadHasItsWords() {
    let report = NetReport(call: "c", verdict: Verdict("reported"), host: "docs.rs", port: 443)
    #expect(report.verdict == .reported)
    #expect(problems(report) == ["Web read, not on the allow list: docs.rs:443"])
  }

  @Test func aCapRefusalHasItsWordsNotTheRulesWords() {
    let send = NetReport(call: "c", verdict: .denied, host: "a.org", port: 443, reason: "send-cap")
    let cap = NetReport(call: "c", verdict: .denied, host: "a.org", port: 443, reason: "read-cap")
    #expect(problems(send) == ["Web read cut off at 4 KB sent: a.org:443"])
    #expect(problems(cap) == ["Web read refused, past the hourly limit: a.org:443"])
  }

  private typealias Verdict = NetReport.Verdict
}
