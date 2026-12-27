import FixtureOwner
import Foundation
import Testing

/// The fixture copies kept beside MacroHarness's tests against their owner, fx-microprotocol's
/// `docs/fixtures/`: the audit session, the `audit-log/` files, and the ones `ShellCommandsTests`,
/// `AgentPackagesTests`, `StartsWithTests`, the emergency, pacing and scratch tests read. A copy
/// is green when it equals the owner's latest release tag or its `main` (`FixtureOwner` says
/// how the owner is found and compared), so an owner mid-edit can't break it. An owner that
/// can't be found is a failure, not a skip. The fix for a failure is a fresh copy, then
/// whatever the new lines need.
struct AuditFixtureDriftTests {
  /// Each copy's resource name, its folder under `Fixtures`, and its path under the owner's
  /// `docs/fixtures/`.
  static let copies: [(name: String, folder: String, owner: String)] = [
    ("audit-session", "Fixtures", "audit-session.jsonl"),
    ("notifications", "Fixtures/audit-log", "audit-log/notifications.jsonl"),
    ("nano", "Fixtures/audit-log", "audit-log/nano.jsonl"),
    ("alerts", "Fixtures/audit-log", "audit-log/alerts.jsonl"),
    ("script-notify", "Fixtures/audit-log", "audit-log/script-notify.jsonl"),
    ("web-reads", "Fixtures/audit-log", "audit-log/web-reads.jsonl"),
    ("shell", "Fixtures", "shell.jsonl"),
    ("agent-packages", "Fixtures", "agent-packages.jsonl"),
    ("starts-with", "Fixtures", "starts-with.jsonl"),
    ("emergency", "Fixtures", "emergency.jsonl"),
    ("pacing", "Fixtures", "pacing.jsonl"),
    ("scratch", "Fixtures", "scratch.jsonl"),
  ]

  @Test(arguments: copies.map(\.name))
  func theCopyMatchesItsOwner(name: String) throws {
    let entry = try #require(Self.copies.first { $0.name == name })
    let copy = try #require(
      Bundle.module.url(
        forResource: entry.name, withExtension: "jsonl", subdirectory: entry.folder))
    let owner = try FixtureOwner("fx-microprotocol/docs/fixtures/" + entry.owner)
    #expect(
      owner.accepts(try Data(contentsOf: copy)),
      Comment(rawValue: owner.message("\(entry.folder)/\(entry.name).jsonl")))
  }
}
