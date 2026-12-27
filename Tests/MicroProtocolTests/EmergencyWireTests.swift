import Foundation
import MacsSharedCore
import Testing

@testable import MicroProtocol

private extension MicaTranscript {
  /// A wire message, as a session would hand it over.
  func apply(_ message: MicaMessage) { apply(.message(message)) }
}

/// The emergency provider on MICA's wire (fx-microprotocol `docs/emergency-provider.md`, fixture
/// `Fixtures/v2/emergency.jsonl`, a copy kept equal to its owner by `FixtureDriftTests`): the
/// flags on `provider-changed` and on a limit, the three record entries, the `claude-accounts`
/// line and the words of an account's windows.
@MainActor struct EmergencyWireTests {
  /// The `by` the fixture's switches carry: a wire value (the human's name on the wire), kept as it is.
  private static let by = "felix"

  private func wires(_ link: String) throws -> [[String: Any]] {
    try RecordReplayTests.lines("emergency.jsonl").compactMap { row in
      row["link"] as? String == link ? row["wire"] as? [String: Any] : nil
    }
  }

  private func message(_ json: String) throws -> MicaMessage {
    try #require(MicaMessage(line: json))
  }

  // MARK: provider-changed

  @Test func aProviderChangedCarriesTheEmergencyFlags() throws {
    #expect(
      try message(
        #"{"type":"provider-changed","name":"fireworks/kimi","usage_limits":false,"emergency":true,"emergency_provider":"fireworks"}"#)
        == .providerChanged(
          name: "fireworks/kimi", usageLimits: false, emergency: true,
          emergencyProvider: "fireworks"))
    #expect(
      try message(
        #"{"type":"provider-changed","name":"claude-code/opus","usage_limits":true,"tier":"large","account":"work","emergency_provider":"fireworks"}"#)
        == .providerChanged(
          name: "claude-code/opus", usageLimits: true, tier: "large", account: "work",
          emergencyProvider: "fireworks"))
  }

  @Test func theFlagsAreAbsentOrCleaned() throws {
    #expect(try message(#"{"type":"provider-changed","name":"a"}"#) == .providerChanged(name: "a"))
    #expect(
      try message(#"{"type":"provider-changed","name":"a","emergency":false,"emergency_provider":""}"#)
        == .providerChanged(name: "a"))
    #expect(
      try message(#"{"type":"provider-changed","name":"a","emergency":"yes"}"#)
        == .providerChanged(name: "a"), "a wrong type is left out")
    #expect(
      try message(#"{"type":"provider-changed","name":"a","emergency_provider":"fi\u001b[0mre"}"#)
        == .providerChanged(name: "a", emergencyProvider: "fi[0mre"))
  }

  @Test func theTranscriptKeepsTheLastFlags() throws {
    let transcript = MicaTranscript()
    transcript.started()
    #expect(!transcript.emergency && transcript.emergencyProvider == nil)
    transcript.apply(
      .providerChanged(name: "fireworks/kimi", emergency: true, emergencyProvider: "fireworks"))
    #expect(transcript.emergency && transcript.emergencyProvider == "fireworks")
    transcript.apply(.providerChanged(name: "claude-code/opus", emergencyProvider: "fireworks"))
    #expect(!transcript.emergency && transcript.emergencyProvider == "fireworks")
    transcript.apply(.providerChanged(name: "claude-code/opus"))
    #expect(!transcript.emergency && transcript.emergencyProvider == nil)
  }

  // MARK: The limit

  @Test func aCreditOutOnTheEmergencyProviderIsFlagged() throws {
    let line = #"{"type":"limit","limit":{"kind":"credit","provider":"fireworks","emergency":true,"since":"2026-11-28 20:55:27+08:00"}}"#
    guard case .limit(let limit?) = try message(line) else {
      Issue.record("not a limit")
      return
    }
    #expect(limit.kind == .credit && limit.provider == "fireworks" && limit.emergency)
    #expect(limit.status == LimitStatus(kind: .credit, emergency: true))
    #expect(limit.status.words(timeZone: .gmt) == "Limited · emergency provider out of credit")
    guard case .limit(let plain?) = try message(#"{"type":"limit","limit":{"kind":"credit"}}"#) else {
      Issue.record("not a limit")
      return
    }
    #expect(!plain.emergency)
    #expect(plain.status.words(timeZone: .gmt) == "Limited · out of credit")
  }

  // MARK: The record entries

  private func entry(_ wire: [String: Any]) throws -> MicaRecordEntry {
    var object = wire
    object["seq"] = 3
    object["at"] = "2026-11-28T20:55:27+08:00"
    return try #require(MicaRecordEntry(object: object))
  }

  @Test func theEntriesDecode() throws {
    let entries = try wires("entry").map(entry)
    #expect(
      entries.map(\.body) == [
        .emergency(state: .on, provider: "fireworks", by: Self.by),
        .emergency(state: .off, provider: "fireworks", by: Self.by),
        .emergencyCompaction(
          summary: "We were fixing the wire.", core: "fireworks", preTokens: 90000,
          postTokens: 4000),
        .emergencyClear(reason: nil),
      ])
  }

  @Test func anEntryWithAnUnknownStateOrNoSummaryIsUnknown() throws {
    let state = try entry(["kind": "emergency", "state": "sideways", "provider": "p", "by": "x"])
    #expect(state.body == .unknown(kind: "emergency"))
    let summary = try entry(["kind": "emergency_compaction", "core": "fireworks"])
    #expect(summary.body == .unknown(kind: "emergency_compaction"))
    let reason = try entry(["kind": "emergency_clear", "reason": "the account reset"])
    #expect(reason.body == .emergencyClear(reason: "the account reset"))
  }

  @Test func aReplayDrawsTheSwitchesAndTheClearAndNotTheCompaction() throws {
    var rows: [MicaTranscript.Content] = []
    for wire in try wires("entry") { MicaReplay.draw(try entry(wire), into: &rows) }
    #expect(
      rows == [
        .notice("Switched to the emergency provider fireworks (by \(Self.by))", .harness),
        .notice("Switched back from the emergency provider fireworks (by \(Self.by))", .harness),
        .notice("Emergency context cleared", .harness),
      ])
    var more: [MicaTranscript.Content] = []
    MicaReplay.draw(
      try entry(["kind": "emergency_clear", "reason": "the account reset"]), into: &more)
    #expect(more == [.notice("Emergency context cleared: the account reset", .harness)])
  }

  // MARK: The accounts' figures

  private let work = Date(timeIntervalSince1970: 1_796_072_400)  // 2026-11-28 20:00:00 UTC

  @Test func theAccountsLineDecodes() throws {
    let wire = try #require(try wires("accounts").first)
    let accounts = ClaudeAccounts(object: wire)
    #expect(accounts.accounts.map(\.name) == ["work", "default"])
    #expect(accounts.emergencyProviders == ["fireworks"])
    #expect(accounts.active?.name == "work")
    let work = try #require(accounts.account(named: "work"))
    #expect(work.usage?.windows.map(\.name) == ["five_hour", "seven_day"])
    #expect(accounts.account(named: "default")?.usage?.windows.map(\.name) == ["seven_day"])
    #expect(accounts.account(named: "nobody") == nil)
  }

  @Test func anAccountsSpendIsItsOwn() throws {
    let wire = try #require(try wires("accounts").first)
    let accounts = ClaudeAccounts(object: wire)
    #expect(accounts.account(named: "work")?.spend == nil)
    let spend = try #require(accounts.account(named: "default")?.spend)
    #expect(spend.used == Money(amountMinor: 120, currency: "USD", exponent: 2))
    #expect(spend.balance == Money(amountMinor: 5000, currency: "USD", exponent: 2))
  }

  @Test func eachOfTwoAccountsDecodesItsOwnSpend() throws {
    func entry(_ name: String, _ used: Int) -> String {
      #"{"name":"\#(name)","spend":{"source":"claude-subscription","fetched_at":1796072000,"#
        + #""used":{"amount_minor":\#(used),"currency":"USD","exponent":2},"account":"\#(name)"}}"#
    }
    let line = #"{"type":"claude-accounts","accounts":["# + entry("a", 100) + "," + entry("b", 200)
      + #",{"name":"c","spend":{"source":""}}]}"#
    let accounts = try #require(ClaudeAccounts(line: line))
    #expect(accounts.account(named: "a")?.spend?.used?.amountMinor == 100)
    #expect(accounts.account(named: "b")?.spend?.used?.amountMinor == 200)
    // A spend that can't be read is left out, and the account stays.
    #expect(accounts.account(named: "c") != nil && accounts.account(named: "c")?.spend == nil)
  }

  @Test func anAccountNeverSeenHasNoFigures() throws {
    let wire = try #require(try wires("accounts").last)
    let accounts = ClaudeAccounts(object: wire)
    #expect(accounts.accounts == [ClaudeAccounts.Account(name: "spare")])
    #expect(accounts.emergencyProviders.isEmpty)
    #expect(accounts.active == nil)
    #expect(accounts.accounts[0].rows(now: work, timeZone: .gmt).isEmpty)
  }

  @Test func theLineIsReadFromItsText() throws {
    #expect(ClaudeAccounts(line: #"{"type":"claude-accounts","accounts":[]}"#) == ClaudeAccounts())
    #expect(ClaudeAccounts(line: #"{"type":"pacing"}"#) == nil)
    #expect(ClaudeAccounts(line: "not json") == nil)
    let hostile = ClaudeAccounts(
      line: #"{"type":"claude-accounts","accounts":[{"name":"w\u001b[1mk","active":true},{"active":true},{"name":"b","active":true}],"emergency_providers":["fire\u0007works",""]}"#)
    #expect(hostile?.accounts.map(\.name) == ["w[1mk", "b"], "a nameless account is skipped")
    #expect(hostile?.active == nil, "two are marked: none is the active one")
    #expect(hostile?.emergencyProviders == ["fireworks"])
  }

  // MARK: The windows' words

  private func window(
    _ name: String, _ utilization: Double?, _ resetsAt: Int?, _ status: String?
  ) -> MicaUsageLimits.Window {
    MicaUsageLimits.Window(
      name: name, utilization: utilization,
      resetsAt: resetsAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }, status: status)
  }

  /// `work` (the fixture's `observed_at`) is 21:00 GMT, 05:00 in GMT+8; the fixture's `resets_at`
  /// 1796083200 is three hours later, the same day in GMT+8.
  private let plus8 = TimeZone(secondsFromGMT: 8 * 3600)!

  @Test func aWindowInUseSaysItsShareAndItsReset() {
    let row = UsageGauge.accountRow(
      window("five_hour", 0.24, 1_796_083_200, "allowed"), now: work, timeZone: plus8)
    #expect(row.label == "5-hour")
    #expect(row.words == "24% · resets 08:00+08:00")
    #expect(!row.isLimited && !row.isFree && row.level == .normal)
    #expect(row.full == "5-hour: " + row.words)
  }

  @Test func aUsedUpWindowSaysLimitedUntilItsReset() {
    let row = UsageGauge.accountRow(
      window("five_hour", 1, 1_796_083_200, "rejected"), now: work, timeZone: plus8)
    #expect(row.words.hasPrefix("limited until ") && row.words.hasSuffix("+08:00"))
    #expect(row.isLimited && !row.isFree && row.level == .error)
    let bare = UsageGauge.accountRow(window("seven_day", nil, nil, "rejected"), now: work)
    #expect(bare.words == "limited" && bare.isLimited)
  }

  @Test func aRejectionGivenOnlyOverallLimitsTheNamedWindow() {
    let limits = MicaUsageLimits(
      source: "claude-subscription", observedAt: work, status: "rejected",
      resetsAt: Date(timeIntervalSince1970: 1_796_083_200), limitingWindow: "five_hour",
      windows: [
        window("five_hour", 1, 1_796_083_200, nil), window("seven_day", 0.3, 1_796_515_200, nil),
      ])
    let rows = UsageGauge.accountRows(limits, now: work, timeZone: plus8)
    #expect(rows[0].words == "limited until 08:00+08:00")
    #expect(rows[0].isLimited && rows[0].level == .error)
    #expect(rows[1].words.hasPrefix("30% · resets ") && !rows[1].isLimited)
    let own = MicaUsageLimits(
      source: "claude-subscription", observedAt: work, status: "rejected",
      limitingWindow: "five_hour",
      windows: [window("five_hour", 0.5, 1_796_083_200, "allowed")])
    #expect(
      !UsageGauge.accountRows(own, now: work, timeZone: plus8)[0].isLimited,
      "a window's own status wins over the overall one")
  }

  @Test func aWindowIsNeverDroppedOnceReset() {
    let later = Date(timeIntervalSince1970: 1_796_083_200 + 60)
    let row = UsageGauge.accountRow(
      window("five_hour", 1, 1_796_083_200, "rejected"), now: later, timeZone: plus8)
    #expect(row.words.hasPrefix("free since ") && row.words.hasSuffix("+08:00"))
    #expect(row.isFree && !row.isLimited && row.level == .normal)
  }

  @Test func anAccountWithNoFiveHourWindowShowsTheWeeklyAlone() throws {
    let wire = try #require(try wires("accounts").first)
    let rows = try #require(ClaudeAccounts(object: wire).account(named: "default"))
      .rows(now: work, timeZone: plus8)
    #expect(rows.map(\.label) == ["Weekly"])
    #expect(rows[0].words.hasPrefix("40% · resets "))
    let both = try #require(ClaudeAccounts(object: wire).account(named: "work"))
      .rows(now: work, timeZone: plus8)
    #expect(both.map(\.label) == ["5-hour", "Weekly"])
  }

  @Test func theOffsetIsWrittenWithItsSign() {
    #expect(UsageGauge.offsetText(plus8, at: work) == "+08:00")
    #expect(UsageGauge.offsetText(.gmt, at: work) == "+00:00")
    #expect(UsageGauge.offsetText(TimeZone(secondsFromGMT: -(3 * 3600 + 1800))!, at: work) == "-03:30")
    let melbourne = TimeZone(identifier: "Australia/Melbourne")!
    #expect(UsageGauge.offsetText(melbourne, at: work) == "+11:00")
    #expect(UsageGauge.offsetTime(work, now: work, timeZone: plus8) == "05:00+08:00")
  }
}
