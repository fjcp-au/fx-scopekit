import Foundation
@testable import MacroHarness
import Testing

/// `roleName` on a summary and on a conversation listing item (133221): the role's name as
/// sent, beside the `role` enum, nil for none, empty or `other`.
struct RoleNameTests {
  private static var item: [String: Any] {
    [
      "location": "/work/arch", "id": "2026-11-27-110500+0800",
      "stamp": "2026-11-27-110500+0800", "short": "11:05", "active_elsewhere": false,
    ]
  }

  private func summary(_ role: Any?) -> HarnessSessionSummary {
    var object: [String: Any] = [:]
    if let role { object["role"] = role }
    return HarnessSessionSummary(object: object)
  }

  private func conversation(_ role: Any?) -> HarnessConversation? {
    var object = Self.item
    if let role { object["role"] = role }
    return HarnessConversation(object: object)
  }

  @Test func anUnknownRoleKeepsItsNameAndTheEnumReadsOther() {
    let s = summary("leadarch")
    #expect(s.roleName == "leadarch")
    #expect(s.role == .other)
  }

  @Test func aKnownRoleGivesBoth() {
    let s = summary("coding")
    #expect(s.roleName == "coding")
    #expect(s.role == .coding)
  }

  @Test func otherEmptyAndAbsentGiveNil() {
    #expect(summary("other").roleName == nil)
    #expect(summary("").roleName == nil)
    #expect(summary(nil).roleName == nil)
    #expect(summary("other").role == .other)
  }

  @Test func aListingItemCarriesTheRoleName() {
    #expect(conversation("designer")?.roleName == "designer")
    #expect(conversation("other")?.roleName == nil)
    #expect(conversation("")?.roleName == nil)
    #expect(conversation(nil)?.roleName == nil)
  }

  @Test func controlCharactersAreDroppedOnBothTypes() {
    #expect(summary("lead\u{0}arch\n").roleName == "leadarch")
    #expect(conversation("lead\u{0}arch\n")?.roleName == "leadarch")
  }

  @Test func aRoleOfOnlyControlCharactersGivesNil() {
    #expect(summary("\u{0}\n\t").roleName == nil)
    #expect(conversation("\u{0}\n")?.roleName == nil)
  }

  @Test func aLongRoleIsCutTo32() {
    let long = String(repeating: "a", count: 40)
    #expect(summary(long).roleName == String(repeating: "a", count: 32))
    #expect(conversation(long)?.roleName == String(repeating: "a", count: 32))
  }

  @Test func onlyTheLowercaseOtherIsNil() {
    #expect(HarnessAgentRole.displayName("Other") == "Other")
    #expect(HarnessAgentRole.displayName("other") == nil)
    #expect(HarnessAgentRole.displayName(nil) == nil)
  }

  @Test func theInitialisersTakeTheNameAndNormaliseIt() {
    #expect(HarnessSessionSummary(roleName: "coordinator").roleName == "coordinator")
    #expect(HarnessSessionSummary(roleName: "other").roleName == nil)
    #expect(HarnessConversation(location: "/w", id: "a", roleName: "reviewer").roleName == "reviewer")
    #expect(HarnessConversation(location: "/w", id: "a").roleName == nil)
  }
}
