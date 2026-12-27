import Foundation
import MacsSharedCore
import Testing

/// The choice sets scki copies from mitp (`ApprovalChoices.coldResumeIDs`, `yesNoCancelIDs`)
/// stay equal to the `approve` frames of mitp's catalog (`Fixtures/protocol-catalog.jsonl`).
struct ChoiceSetPinTests {
  /// The choice ids of the catalog's outbound `approve` frames that carry choices.
  private static func approveChoiceSets() throws -> [(command: String, ids: Set<String>)] {
    try WireTests.fixtureLines().compactMap { line in
      guard line.isCatalog, line.isOutbound, let object = line.wire as? [String: Any],
        object["type"] as? String == "approve",
        let choices = object["choices"] as? [[String: Any]]
      else { return nil }
      return (
        object["command"] as? String ?? "",
        Set(choices.compactMap { $0["id"] as? String })
      )
    }
  }

  @Test func theColdResumeSetIsMitpsGate() throws {
    let sets = try Self.approveChoiceSets()
    #expect(sets.contains { $0.ids == ApprovalChoices.coldResumeIDs })
  }

  /// Pins `yesNoCancelIDs` and `questionPrefix` to the yes/no gate's `approve` frame
  /// (command `ask-yes-no: QUESTION`, choices yes, no, cancel).
  @Test func theYesNoSetAndPrefixAreMitps() throws {
    let sets = try Self.approveChoiceSets()
    let yesNo = try #require(sets.first { $0.ids == ApprovalChoices.yesNoCancelIDs })
    #expect(yesNo.command.hasPrefix(ApprovalChoices.questionPrefix))
  }
}
