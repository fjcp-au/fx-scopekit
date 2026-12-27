/// A conversation row's mail-recipient mark, the same on the Mac and the phone: which
/// conversation is its microspace's mail recipient, and whether the user nominated it (Make
/// Mail Recipient: it stays until he nominates another or stops it) or it follows him
/// (the conversation he last started).
///
/// A recipient is named by its stamp (`2026-11-07-212940+1100`, fx-macromail 0.9.0 on),
/// and a row by its directory name, slug and all, so the two are compared by stamp: a
/// rename changes the slug, never the stamp.
public enum MailRecipientMark: Equatable, Sendable {
  /// The recipient because it's the conversation the user last started.
  case followed
  /// The recipient because the user nominated it.
  case nominated

  /// The mark for `conversation`, given its microspace's `recipient` (as the mover
  /// reports it, by stamp or full name) and whether that recipient was nominated; nil
  /// when the conversation isn't the recipient, or either is unknown.
  public init?(conversation: String?, recipient: String?, nominated: Bool) {
    guard let conversation, let recipient,
      Self.sameConversation(conversation, recipient)
    else { return nil }
    self = nominated ? .nominated : .followed
  }

  /// `YYYY-MM-DD-hhmmss+hhmm`.
  public static let stampLength = 22

  /// A conversation's stamp: the first `stampLength` characters of its name.
  public static func stamp(of conversation: String) -> String {
    String(conversation.prefix(stampLength))
  }

  /// Whether two conversation names (a bare stamp, or a stamp and a slug) are the same
  /// conversation: the same stamp.
  public static func sameConversation(_ a: String, _ b: String) -> Bool {
    stamp(of: a) == stamp(of: b)
  }

  /// The SF Symbol: filled when nominated, outlined while it follows the user.
  public var symbol: String {
    switch self {
    case .nominated: "envelope.fill"
    case .followed: "envelope"
    }
  }

  /// The tooltip.
  public var help: String {
    switch self {
    case .nominated:
      "The microspace's mail recipient, nominated: it stays until you nominate another or stop it"
    case .followed:
      "The microspace's mail recipient, following the conversation you last started"
    }
  }

  /// The words a row's accessibility label adds.
  public var accessibilityLabel: String {
    switch self {
    case .nominated: "nominated mail recipient"
    case .followed: "mail recipient"
    }
  }
}
