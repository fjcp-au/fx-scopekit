import Foundation
@testable import MacroHarness
import Testing

/// The macromail address display (`MailAddressDisplay`), shared by the Mac and the phone.
@Suite struct MailAddressDisplayTests {
  let stamp = "2026-11-20-101500+1100"

  private func conversation(
    _ stamp: String, slug: String?, location: String = "microagent/fx-microharness"
  ) -> HarnessConversation {
    HarnessConversation(
      location: location, id: slug.map { "\(stamp)-\($0)" } ?? stamp, stamp: stamp,
      short: slug ?? "10:15:00", slug: slug)
  }

  @Test func aRecipientReadsAsCodeSlashName() {
    let list = [conversation(stamp, slug: "comms")]
    let to = MailAddressDisplay.recipient(code: "arch", conversation: stamp, conversations: list)
    #expect(to.text == "arch/comms")
    #expect(to.nameText == "comms" && to.isResolved)
  }

  @Test func theNameIsTheConversationsCurrentOneWhateverTheStampCameAs() {
    // Renamed since the message: the list has the new slug. A full directory name (with a
    // stale slug) as the message's value names the same conversation.
    let list = [conversation(stamp, slug: "comms-renamed")]
    for given in [stamp, "\(stamp)-comms", "\(stamp)-an-older-name"] {
      let to = MailAddressDisplay.recipient(code: "arch", conversation: given, conversations: list)
      #expect(to.text == "arch/comms-renamed", "\(given)")
    }
  }

  @Test func anUnnamedConversationShowsItsShortName() {
    let list = [conversation(stamp, slug: nil)]
    let to = MailAddressDisplay.recipient(code: "arch", conversation: stamp, conversations: list)
    #expect(to.text == "arch/10:15:00")
  }

  @Test func aStampWithNoConversationShowsTheStampItself() {
    let list = [conversation("2026-11-19-090000+1100", slug: "other")]
    let to = MailAddressDisplay.recipient(code: "arch", conversation: stamp, conversations: list)
    #expect(to.text == "arch/\(stamp)")
    #expect(to.name == .unresolved(stamp) && !to.isResolved)
    // An empty list (not loaded yet) is the same.
    let none = MailAddressDisplay.recipient(code: "arch", conversation: stamp, conversations: [])
    #expect(none.text == "arch/\(stamp)")
  }

  @Test func noToConversationIsTheDefaultReceiver() {
    let list = [conversation(stamp, slug: "comms")]
    for missing in [nil, ""] as [String?] {
      let to = MailAddressDisplay.recipient(code: "arch", conversation: missing, conversations: list)
      #expect(to.text == "arch/(recipient)" && to.name == .receiver)
      #expect(to.nameText == "(recipient)")
    }
  }

  @Test func aSenderWithNoConversationIsJustItsCode() {
    let from = MailAddressDisplay.sender(code: "macs", conversation: nil, conversations: [])
    #expect(from.text == "macs" && from.nameText == nil)
    let list = [conversation(stamp, slug: "comms")]
    #expect(
      MailAddressDisplay.sender(code: "arch", conversation: stamp, conversations: list).text
        == "arch/comms")
    #expect(
      MailAddressDisplay.sender(code: "arch", conversation: "gone", conversations: list).text
        == "arch/gone")
  }

  /// The real forms: a delivery's `toMicrobox` is a filesystem path, a conversation's
  /// `location` is relative to the macrospace root (`.` for the root itself).
  @Test func theMicrospacePicksBetweenTwoListsOfTheSameStamp() {
    let list = [
      conversation(stamp, slug: "elsewhere", location: "scopes/fx-scopekit"),
      conversation(stamp, slug: "comms", location: "microagent/fx-microharness"),
      conversation(stamp, slug: "root", location: "."),
    ]
    let path = "/Users/me/Development/fx-agents/microagent/fx-microharness"
    #expect(
      MailAddressDisplay.recipient(
        code: "arch", conversation: stamp, conversations: list, microspace: path
      ).text == "arch/comms")
    #expect(
      MailAddressDisplay.recipient(
        code: "arch", conversation: stamp, conversations: list,
        microspace: "/Users/me/Development/fx-agents/scopes/fx-scopekit"
      ).text == "arch/elsewhere")
    // A path that ends with the location only at a directory boundary matches.
    #expect(!MailAddressDisplay.isLocation("harness", of: path))
    #expect(MailAddressDisplay.isLocation("microagent/fx-microharness", of: path))
    #expect(MailAddressDisplay.isLocation(".", of: ".") && !MailAddressDisplay.isLocation(".", of: path))
    #expect(!MailAddressDisplay.isLocation("a", of: nil) && !MailAddressDisplay.isLocation("a", of: ""))
    // A path that matches none leaves the first.
    // Without it, the first.
    #expect(
      MailAddressDisplay.recipient(code: "arch", conversation: stamp, conversations: list).text
        == "arch/elsewhere")
  }

  @Test func anEmptyCodeLeavesTheNameAlone() {
    let list = [conversation(stamp, slug: "comms")]
    #expect(
      MailAddressDisplay.recipient(code: "", conversation: stamp, conversations: list).text
        == "comms")
  }
}
