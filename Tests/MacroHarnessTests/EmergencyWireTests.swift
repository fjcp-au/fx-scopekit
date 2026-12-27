import Foundation
import MacsSharedCore
@testable import MacroHarness
import Testing

/// The emergency provider's wire (fx-microprotocol `docs/emergency-provider.md`) against mitp's
/// fixture `docs/fixtures/emergency.jsonl` (copied as `Fixtures/emergency.jsonl`, kept equal to
/// it by `AuditFixtureDriftTests`): the scope, the requests, the answer, the flags on the
/// summary and the listing, the limit's flag, `claude-accounts` as a harness message, and
/// `placed`.
struct EmergencyWireTests {
  /// The `wire` of each fixture line whose `link` is `link`, in order, as the file's JSON.
  private func wires(_ link: String) throws -> [[String: Any]] {
    let url = try #require(
      Bundle.module.url(forResource: "emergency", withExtension: "jsonl", subdirectory: "Fixtures"))
    let text = try String(contentsOf: url, encoding: .utf8)
    return try text.split(separator: "\n").compactMap { line in
      let object = try JSONSerialization.jsonObject(with: Data(line.utf8))
      let row = try #require(object as? [String: Any])
      guard row["link"] as? String == link else { return nil }
      return row["wire"] as? [String: Any]
    }
  }

  private static var item: [String: Any] {
    [
      "location": "/work/arch", "id": "2026-11-27-110500+0800",
      "stamp": "2026-11-27-110500+0800", "short": "11:05", "active_elsewhere": false,
    ]
  }

  // MARK: The scope and the requests

  @Test func theScopesDecodeAndAreValid() throws {
    let scopes = try wires("scope").compactMap(EmergencyScope.init(object:))
    #expect(scopes == [.agents(["engineer", "arch/comms"]), .all])
    #expect(scopes.allSatisfy { $0.isValid })
  }

  @Test func anInvalidScopeIsSaidSo() {
    #expect(!EmergencyScope.agents([]).isValid)
    #expect(!EmergencyScope.agents(["a", ""]).isValid)
    #expect(!EmergencyScope.agents(["all"]).isValid, "the name `all` is reserved")
    #expect(EmergencyScope.agents(["arch/All"]).isValid)
    #expect(EmergencyScope.agents(["All"]).isValid, "the harness compares exactly")
    #expect(EmergencyScope.agents(["arch/x"]).isValid)
    #expect(EmergencyScope.all.isValid)
    #expect(EmergencyScope(object: [:]) == nil)
    #expect(EmergencyScope(object: ["all": false]) == nil, "all is sent only when true")
    #expect(EmergencyScope(object: ["all": true, "agents": ["a"]]) == .all)
  }

  @Test func aClientSendsOnlyAddresses() {
    #expect(EmergencyScope.all.isValidFromClient)
    #expect(EmergencyScope.agents(["arch/engineer", "arch/comms"]).isValidFromClient)
    #expect(!EmergencyScope.agents(["engineer"]).isValidFromClient, "a bare name is refused")
    #expect(!EmergencyScope.agents(["arch/engineer", "comms"]).isValidFromClient)
    #expect(!EmergencyScope.agents(["arch/"]).isValidFromClient)
    #expect(!EmergencyScope.agents(["/x"]).isValidFromClient)
    #expect(!EmergencyScope.agents(["a/b/c"]).isValidFromClient)
    #expect(!EmergencyScope.agents([]).isValidFromClient)
  }

  @Test func theRequestsAreTheCatalogsForms() {
    #expect(
      HarnessRequest.emergencyOn(.agents(["engineer", "arch/comms"])).wireLine(req: "e1")
        == #"{"agents":["engineer","arch/comms"],"req":"e1","type":"emergency-on"}"#)
    #expect(
      HarnessRequest.emergencyOn(.all).wireLine(req: "e2")
        == #"{"all":true,"req":"e2","type":"emergency-on"}"#)
    #expect(
      HarnessRequest.emergencyOff(.agents(["engineer"])).wireLine(req: "e3")
        == #"{"agents":["engineer"],"req":"e3","type":"emergency-off"}"#)
    #expect(
      HarnessRequest.emergencyOff(.all).wireLine(req: nil) == #"{"all":true,"type":"emergency-off"}"#)
    #expect(HarnessRequest.emergencyOn(.all).session == nil)
  }

  // MARK: The answer

  @Test func theResultsDecode() throws {
    let results = try wires("result").compactMap(EmergencyAgentResult.init(object:))
    #expect(
      results == [
        EmergencyAgentResult(
          agent: "arch/engineer", outcome: .switched,
          model: (from: "claude-code/opus (large)", to: "fireworks/kimi (large)"),
          resetsAt: Date(timeIntervalSince1970: 1_796_083_200)),
        EmergencyAgentResult(agent: "arch/comms", outcome: .already),
        EmergencyAgentResult(
          agent: "arch/old", outcome: .notSwitched,
          detail: "no emergency provider is set for this microspace"),
        EmergencyAgentResult(
          agent: "arch/x", outcome: .refused, detail: "the agent is mid-turn on a shell"),
      ])
  }

  @Test func aResultReadsWhatItCan() throws {
    let result = try #require(
      EmergencyResult(
        object: [
          "req": "e2", "detail": "no emergency provider is set",
          "results": [["agent": "a/b", "outcome": "teleported"], ["outcome": "switched"]],
        ]))
    #expect(result.req == "e2")
    #expect(result.detail == "no emergency provider is set")
    #expect(
      result.results == [EmergencyAgentResult(agent: "a/b", outcome: .other)],
      "an unknown outcome is `other`; a result without an agent is skipped")
    #expect(EmergencyResult(object: ["results": []]) == nil, "no req: not an answer")
    #expect(EmergencyResult(object: ["req": "e"])?.results == [])
    #expect(EmergencyResult(object: ["req": "e", "detail": ""])?.detail == nil)
  }

  @Test func aResultsTextIsCleanedAndCapped() throws {
    let long = String(repeating: "x", count: 500)
    let result = try #require(
      EmergencyResult(
        object: [
          "req": "e3", "detail": "bad\u{1B}[31m\u{7}line\n" + long,
          "results": [["agent": "a/\u{1B}b\u{0}", "outcome": "refused", "detail": long]],
        ]))
    let all = [result.detail ?? ""] + result.results.map { $0.agent } + result.results.map { $0.detail ?? "" }
    for text in all {
      #expect(!text.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F })
    }
    #expect((result.detail ?? "").count <= 200)
    #expect(result.results.first?.agent.hasPrefix("a/") == true)
    #expect((result.results.first?.detail ?? "").count <= 200)
  }

  // MARK: The flags

  @Test func theSummaryCarriesTheFlags() throws {
    let flags = try wires("flags")
    let switched = HarnessSessionSummary(object: flags[0])
    #expect(switched.emergency)
    #expect(switched.emergencyProvider == "fireworks")
    #expect(!switched.canSwitchToEmergency, "already on it")
    let could = HarnessSessionSummary(object: flags[1])
    #expect(!could.emergency)
    #expect(could.emergencyProvider == "fireworks")
    #expect(could.canSwitchToEmergency)
    let none = HarnessSessionSummary(object: [:])
    #expect(!none.emergency && none.emergencyProvider == nil && !none.canSwitchToEmergency)
  }

  @Test func aFileSessionTakesItsAgentsFlags() throws {
    let flags = try wires("flags")
    var summary = HarnessSessionSummary(object: [:])
    summary.agentSummary = HarnessSessionSummary(object: flags[0])
    #expect(summary.agentEmergency)
    #expect(summary.agentEmergencyProvider == "fireworks")
    summary.agentSummary = HarnessSessionSummary(object: flags[1])
    #expect(!summary.agentEmergency)
    #expect(summary.canSwitchToEmergency)
  }

  @Test func theListingCarriesTheFlags() throws {
    let flags = try wires("flags")
    let switched = try #require(HarnessConversation(object: Self.item.merging(flags[0]) { $1 }))
    #expect(switched.emergency)
    #expect(switched.emergencyProvider == "fireworks")
    let could = try #require(HarnessConversation(object: Self.item.merging(flags[1]) { $1 }))
    #expect(!could.emergency)
    #expect(could.emergencyProvider == "fireworks")
    let none = try #require(HarnessConversation(object: Self.item))
    #expect(!none.emergency && none.emergencyProvider == nil)
  }

  @Test func theProviderNameIsCleaned() {
    let summary = HarnessSessionSummary(
      object: ["emergency_provider": "fire\u{1B}[31mworks" + String(repeating: "x", count: 60)])
    #expect(summary.emergencyProvider == "fire[31mworks" + String(repeating: "x", count: 19))
    #expect(HarnessSessionSummary(object: ["emergency_provider": ""]).emergencyProvider == nil)
  }

  // MARK: The limit

  @Test func aCreditOutOnTheEmergencyProviderSaysSo() throws {
    let limit = try #require(try wires("limit").first)
    let summary = HarnessSessionSummary(object: ["state": "limited", "limit": limit])
    let status = try #require(summary.limitStatus)
    #expect(status == LimitStatus(kind: .credit, emergency: true))
    #expect(status.words() == "Limited · emergency provider out of credit")
    let plain = HarnessSessionSummary(object: ["limit": ["kind": "credit"]])
    #expect(plain.limit == LimitStatus(kind: .credit))
    #expect(plain.limit?.words() == "Limited · out of credit")
  }

  // MARK: The accounts

  @Test func theAccountsLineIsCarriedAsAPayload() throws {
    let accounts = try wires("accounts")
    let line = try String(
      decoding: JSONSerialization.data(
        withJSONObject: accounts[0].merging(["type": "claude-accounts"]) { $1 },
        options: [.sortedKeys]), as: UTF8.self)
    guard case .claudeAccounts(let payload)? = HarnessMessage(line: line) else {
      Issue.record("not a claude-accounts message")
      return
    }
    let object = try #require(
      try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any])
    #expect(object["type"] as? String == "claude-accounts")
    #expect((object["accounts"] as? [Any])?.count == 2)
    #expect(HarnessMessage(line: line)?.session == nil)
  }

  // MARK: placed

  @Test func placedIsAnUntrustedNote() {
    let note = "moved from tools/inner/notes.md: it is in a nested microspace"
    #expect(HarnessSessionSummary(object: ["placed": note]).placed == note)
    #expect(HarnessSessionSummary(object: ["placed": note]).agentPlaced == note)
    #expect(HarnessSessionSummary(object: [:]).placed == nil)
    #expect(HarnessSessionSummary(object: ["placed": ""]).placed == nil)
    #expect(HarnessSessionSummary(object: ["placed": 7]).placed == nil)
    #expect(HarnessSessionSummary(object: ["placed": "a\u{1B}[2Jb"]).placed == "a[2Jb")
    let long = HarnessSessionSummary(object: ["placed": String(repeating: "y", count: 500)])
    #expect(long.placed?.count == HarnessPlacedNote.maxLength)
    let listed = HarnessConversation(object: Self.item.merging(["placed": note]) { $1 })
    #expect(listed?.placed == note)
    #expect(HarnessConversation(object: Self.item)?.placed == nil)
  }

  @Test func thePushNamesAreTheWires() {
    #expect(EmergencyPush.limitedEmergency == "limited-emergency")
    #expect(EmergencyPush.emergencyOver == "emergency-over")
    #expect(EmergencyPush.accountResetCollapseID == "account-reset")
  }
}
