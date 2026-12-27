import Foundation
import Testing

@testable import MacroHarness

/// The resumed shells (fx-microprotocol 8.4.0, `docs/shells.md`, `docs/resume-queue.md`,
/// `docs/turn-context.md`, `docs/audit-log.md`).
@MainActor
struct ResumeShellsTests {
  private let queue = """
    {"type":"resume-queue","state":"running","entries":[{"microspace":"_common/fx-microprotocol","stamp":"2026-12-02-081500+1100","name":"engineer","address":"mitp/engineer","why":"shells","state":"queued","shells":["now-wave","dev"]},{"microspace":"m","stamp":"s2","why":"mid-turn","state":"queued"}]}
    """

  @Test func aShellsEntryDecodesWithItsLabels() throws {
    let snapshot = try #require(ResumeSnapshot(payload: queue))
    #expect(snapshot.entries[0].why == .shells)
    #expect(snapshot.entries[0].shells == ["now-wave", "dev"])
    #expect(snapshot.entries[1].shells.isEmpty)
  }

  @Test func theWordsNameTheShells() throws {
    let snapshot = try #require(ResumeSnapshot(payload: queue))
    #expect(snapshot.words(for: snapshot.entries[0]) == "Waiting its turn, with its shells: now-wave, dev")
    #expect(snapshot.words(for: snapshot.entries[1]) == "Waiting its turn")
  }

  @Test func theAuditRowsDecode() {
    func entry(_ event: String) -> AuditEntry {
      AuditEntry(
        seq: 1, at: "2026-12-02 12:00:00+11:00", kind: "harness", agent: nil, conversation: nil,
        microspace: "/x", host: "h",
        fields: [
          "event": .string(event), "agent": .string("mitp/engineer"),
          "shells": .array([
            .object(["label": .string("dev"), "command": .string("npm run dev")])
          ]),
        ])
    }
    let resumed = AuditShells(entry("shells-resumed"))
    #expect(resumed?.dropped == false)
    #expect(resumed?.shells == [.init(label: "dev", command: "npm run dev")])
    #expect(resumed?.summary == "Shells resumed for mitp/engineer: dev")
    #expect(AuditShells(entry("shells-dropped"))?.summary == "Shells dropped for mitp/engineer: dev")
    #expect(AuditShells(entry("resume-queue")) == nil)
    #expect(entry("shells-resumed").isRoutine == false)
  }
}
