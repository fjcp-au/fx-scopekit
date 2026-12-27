import MacsSharedCore
import Testing

/// The recipient mark both apps draw (arch for the user, 12 Nov, after "no solid envelopes
/// except isos" on the phone): matched by stamp, filled when nominated.
struct MailRecipientMarkTests {
  let stamp = "2026-11-07-212940+1100"

  /// the user's case: conversations renamed, recipients stored as bare stamps (or a full
  /// name, or a stale slug); each names the same conversation.
  @Test(arguments: [
    "2026-11-07-212940+1100", "2026-11-07-212940+1100-macs", "2026-11-07-212940+1100-old-name",
  ])
  func theRecipientMatchesByStamp(_ recipient: String) {
    let renamed = "2026-11-07-212940+1100-macs-renamed"
    #expect(MailRecipientMark(conversation: renamed, recipient: recipient, nominated: true) == .nominated)
    #expect(MailRecipientMark(conversation: renamed, recipient: recipient, nominated: false) == .followed)
    #expect(MailRecipientMark(conversation: stamp, recipient: recipient, nominated: true) == .nominated)
  }

  @Test func anotherConversationOrAnUnknownOneHasNoMark() {
    #expect(
      MailRecipientMark(
        conversation: "2026-11-07-212939+1100-isos", recipient: stamp, nominated: true) == nil)
    #expect(MailRecipientMark(conversation: nil, recipient: stamp, nominated: true) == nil)
    #expect(MailRecipientMark(conversation: stamp, recipient: nil, nominated: true) == nil)
  }

  @Test func theSymbolTooltipAndWords() {
    #expect(MailRecipientMark.nominated.symbol == "envelope.fill")
    #expect(MailRecipientMark.followed.symbol == "envelope")
    #expect(MailRecipientMark.nominated.help.contains("nominated"))
    #expect(MailRecipientMark.followed.help.contains("following"))
    #expect(MailRecipientMark.nominated.accessibilityLabel == "nominated mail recipient")
    #expect(MailRecipientMark.followed.accessibilityLabel == "mail recipient")
  }

  @Test func theStamp() {
    #expect(MailRecipientMark.stamp(of: "2026-11-07-212940+1100-macs") == stamp)
    #expect(MailRecipientMark.stamp(of: stamp) == stamp)
    #expect(MailRecipientMark.sameConversation(stamp + "-a", stamp + "-b"))
    #expect(!MailRecipientMark.sameConversation(stamp, "2026-11-07-212939+1100"))
  }
}
