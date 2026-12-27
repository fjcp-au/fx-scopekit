import FixtureOwner
import Foundation
import Testing

/// The fixture copies against their owners: the catalog and the record fixtures are
/// fx-microprotocol's, the recorded session fx-microharness's. A copy is green when it
/// equals the owner's latest release tag or its `main` (`FixtureOwner` says how the owner is
/// found and compared), so an owner's edit in progress can't turn this red. The other tests
/// decode the pinned copies; this suite fails when a copy matches neither version, so the
/// copies can't silently go stale (they sat at MICA 1.40.0 through protocol 2). An owner that
/// can't be found is a failure, not a skip. The fix for a failure is a fresh copy, then
/// whatever the new lines need.
struct FixtureDriftTests {
  static let catalog = "fx-microprotocol/docs/protocol-catalog.jsonl"
  static let session = "fx-microharness/docs/protocol-session.jsonl"
  static let records = "fx-microprotocol/docs/fixtures"

  @Test(arguments: [
    ("protocol-catalog.jsonl", catalog), ("protocol-session.jsonl", session),
  ])
  func theCopyMatchesItsOwner(copy: String, owner: String) throws {
    let source = try FixtureOwner(owner)
    #expect(
      source.accepts(try Data(contentsOf: WireTests.fixture(copy))),
      Comment(rawValue: source.message("Fixtures/\(copy)")))
  }

  @Test func theRecordFixturesMatchTheirOwner() throws {
    let source = try FixtureOwner(Self.records)
    let copy = try WireTests.fixture("v2")
    // `audit-session.jsonl` is the audit session's, copied beside MacroHarness's tests and kept
    // identical by `AuditFixtureDriftTests`, not a record fixture of this target
    let names = try FileManager.default.contentsOfDirectory(atPath: copy.path)
      .filter { $0.hasSuffix(".jsonl") && $0 != "audit-session.jsonl" }.sorted()
    #expect(!names.isEmpty)
    let problems = source.directoryProblems(
      names, ignoring: ["audit-session.jsonl"],
      copy: { try? Data(contentsOf: copy.appendingPathComponent($0)) })
    #expect(
      problems.isEmpty,
      Comment(
        rawValue: source.message("Fixtures/v2/") + ": " + problems.joined(separator: "; ")))
  }
}
