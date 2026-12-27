import FixtureOwner
import Foundation
import Testing

/// The pinned catalog against its owner, fx-macromail's `docs/protocol-fixtures.jsonl`. The
/// copy is green when it equals the owner's latest release tag or its `main` (`FixtureOwner`
/// says how the owner is found and compared). The other tests decode the pinned copy, so a
/// mover mid-edit can't break them. An owner that can't be found is a failure, not a skip.
/// The fix for a failure is a fresh copy, then whatever the new lines need.
struct FixtureDriftTests {
  static let catalog = "fx-macromail/docs/protocol-fixtures.jsonl"

  @Test func theProtocolCatalogMatchesFXMacromails() throws {
    let owner = try FixtureOwner(Self.catalog)
    #expect(
      owner.accepts(try Data(contentsOf: WireTests.fixture("protocol-fixtures.jsonl"))),
      Comment(rawValue: owner.message("Fixtures/protocol-fixtures.jsonl")))
  }
}
