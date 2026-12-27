import FixtureOwner
import Foundation
import Testing

/// The log fixtures' copies (`Fixtures/lines.json`, `Fixtures/files.json`) against their owner,
/// fx-microprotocol's `crates/microprotocol-log/tests/fixture/`. A copy is green when it equals
/// the owner's latest release tag or its `main` (`FixtureOwner` says how the owner is found and
/// compared), so an owner mid-edit can't break it. An owner that can't be found is a failure,
/// not a skip. The fix for a failure is a fresh copy, then whatever the new cases need.
struct LogFixtureDriftTests {
  private static let ownerDir = "fx-microprotocol/crates/microprotocol-log/tests/fixture/"

  @Test(arguments: ["lines.json", "files.json"])
  func theCopyMatchesItsOwner(name: String) throws {
    let copy = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
    let owner = try FixtureOwner(Self.ownerDir + name)
    #expect(
      owner.accepts(try Data(contentsOf: copy)),
      Comment(rawValue: owner.message("Fixtures/\(name)")))
  }
}
