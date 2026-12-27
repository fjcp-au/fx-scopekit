import Foundation
@testable import MacroHarness
import Testing

/// fx-microprotocol 7.6.0's web reads (arch's `docs/2026-11-29-web-reads-reported-design.md`,
/// scki-1): a `sandbox` `reported` and the cap refusals are notable, the first `read-cap` is an
/// alert, and each row has its words.

private func sandbox(_ event: String, detail: String? = nil) -> AuditEntry {
  var fields: [String: AuditValue] = [
    "event": .string(event), "op": .string("network"), "target_host": .string("docs.rs"),
    "target_port": .int(443),
  ]
  if let detail { fields["detail"] = .string(detail) }
  return AuditEntry(
    seq: 1, at: "2026-11-29 20:00:00+08:00", kind: "sandbox", agent: "a/b", conversation: nil,
    fields: fields)
}

@Suite struct WebReadsAuditTests {
  @Test func aReportedReadIsNotableAndNotAnAlert() {
    let entry = sandbox("reported")
    #expect(entry.isNotable)
    #expect(!entry.isAlert)
    #expect(entry.eventHeadline == "Web read, not on the allow list: docs.rs")
  }

  @Test func theCapRefusalsAreNotableAndOnlyTheFirstReadCapAlerts() {
    let first = sandbox("denied", detail: "read-cap")
    let again = sandbox("denied", detail: "read-cap-again")
    let send = sandbox("denied", detail: "send-cap")
    #expect(first.isNotable && first.isAlert)
    #expect(again.isNotable && !again.isAlert)
    #expect(send.isNotable && !send.isAlert)
    #expect(first.eventHeadline == "Web read refused, past the hourly limit: docs.rs")
    #expect(again.eventHeadline == first.eventHeadline)
    #expect(send.eventHeadline == "Web read cut off at 4 KB sent: docs.rs")
  }

  @Test func anOrdinaryDenialStaysQuiet() {
    let entry = sandbox("denied")
    #expect(!entry.isNotable && !entry.isAlert)
    #expect(entry.eventHeadline == "Denied: network to docs.rs:443")
  }
}

@Suite struct WebReadsFixtureTests {
  private func entries() throws -> [AuditEntry] {
    let url = try #require(
      Bundle.module.url(
        forResource: "web-reads", withExtension: "jsonl", subdirectory: "Fixtures/audit-log"))
    return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map { line in
      let object = try #require(
        JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
      return try #require(AuditEntry(object: object))
    }
  }

  @Test func theNotableAndAlertEntriesAreTheOnesTheDesignNames() throws {
    let all = try entries()
    #expect(all.filter { $0.isNotable }.map { $0.seq } == [1, 2, 4, 5, 6])
    #expect(all.filter { $0.isAlert }.map { $0.seq } == [4])
    #expect(all.filter { $0.isRoutine }.isEmpty)
  }

  @Test func thePushForAWebReadSaysWhatItWas() throws {
    let push = try #require(try entries().first { $0.seq == 3 })
    #expect(push.eventHeadline?.contains("Web read alert") == true)
  }
}
