import Foundation
import MacsSharedCore

/// How a macromail message's recipient and sender read on screen, the same on the Mac and
/// the phone: `CODE/NAME` (`arch/comms`), the microspace's code and the conversation the
/// message names (`to-conversation`, `from-conversation`) at its current name.
///
/// Pure: the conversation list is an input (`HarnessConversationList.items`, or a
/// microspace's conversations from any other source), so a front end passes what it has.
///
/// A message shows `CODE/NAME` only when the app passes the full list of conversations (the
/// `conversations` request with no `location` returns every microspace's). With one
/// microspace's list, a message for any other falls back to `CODE/<stamp>`.
///
/// ```swift
/// let to = MailAddressDisplay.recipient(
///   code: delivery.to, conversation: delivery.toConversation,
///   conversations: list.items ?? [], microspace: delivery.toMicrobox)
/// Text(to.text)            // "arch/comms"
/// ```
public struct MailAddressDisplay: Equatable, Sendable {
  /// What the conversation part of the address came to.
  public enum Name: Equatable, Sendable {
    /// The conversation, found: its current short name (the slug, or an unnamed one's time).
    case conversation(String)
    /// The message names a conversation the list doesn't have: its stamp, as it was given.
    case unresolved(String)
    /// A recipient with no `to-conversation`: the microspace's default receiver.
    case receiver
    /// A sender with no `from-conversation`: nothing to add to the code.
    case none
  }

  /// The microspace's code (`arch`), as the message gives it.
  public var code: String
  public var name: Name

  public init(code: String, name: Name) {
    self.code = code
    self.name = name
  }

  /// What a recipient with no `to-conversation` reads as.
  public static let receiverText = "(recipient)"

  /// The text to show: `CODE/NAME`; `CODE/STAMP` for an unknown conversation;
  /// `CODE/(recipient)` for the default receiver; the bare code for a sender with no
  /// conversation. The one place the shape is decided.
  public var text: String {
    let part: String?
    switch name {
    case .conversation(let short): part = short
    case .unresolved(let stamp): part = stamp
    case .receiver: part = Self.receiverText
    case .none: part = nil
    }
    guard let part else { return code }
    return code.isEmpty ? part : "\(code)/\(part)"
  }

  /// The conversation part alone (`comms`, `(recipient)`), nil for a sender with none.
  public var nameText: String? {
    switch name {
    case .conversation(let short): short
    case .unresolved(let stamp): stamp
    case .receiver: Self.receiverText
    case .none: nil
    }
  }

  /// Whether the conversation was found in the list.
  public var isResolved: Bool {
    if case .conversation = name { return true }
    return false
  }

  /// A message's recipient: `code` is its `to`, `conversation` its `to-conversation`.
  /// `microspace` (a delivery's `toMicrobox`, a filesystem path), when given, picks the
  /// right conversation if two microspaces somehow list the same stamp: the one whose
  /// `location` (relative to the macrospace root, `.` for the root itself) the path ends
  /// with. A path that matches none leaves the first.
  public static func recipient(
    code: String, conversation: String?, conversations: [HarnessConversation],
    microspace: String? = nil
  ) -> MailAddressDisplay {
    guard let wanted = nonEmpty(conversation) else {
      return MailAddressDisplay(code: code, name: .receiver)
    }
    return MailAddressDisplay(
      code: code, name: resolve(wanted, in: conversations, microspace: microspace))
  }

  /// A message's sender: `code` is its `from`, `conversation` its `from-conversation`; a
  /// header with none leaves the bare code.
  public static func sender(
    code: String, conversation: String?, conversations: [HarnessConversation],
    microspace: String? = nil
  ) -> MailAddressDisplay {
    guard let wanted = nonEmpty(conversation) else {
      return MailAddressDisplay(code: code, name: .none)
    }
    return MailAddressDisplay(
      code: code, name: resolve(wanted, in: conversations, microspace: microspace))
  }

  /// What to show for a message end. The lookup by conversation stamp wins when it found the
  /// conversation (it has the current name, so a rename shows). Otherwise the `from-agent` or
  /// `to-agent` header (`CODE/NAME`, written by fx-macromail) fills in, but only when it is
  /// plain text and its code is `fallback`'s (the header is the sender's own word, so a
  /// code that isn't the message's is ignored); else `fallback`'s text.
  public static func text(agentHeader: String?, fallback: MailAddressDisplay) -> String {
    if fallback.isResolved { return fallback.text }
    guard let header = UntrustedText.display(agentHeader, max: 64),
      let slash = header.firstIndex(of: "/"),
      header[..<slash] == fallback.code, header.index(after: slash) < header.endIndex
    else { return fallback.text }
    return header
  }

  /// `YYYY-MM-DD-hhmmss+hhmm`: a conversation's stamp is the first this many characters of
  /// its name, so a stamp, a full directory name and a stale slug all name the same one.
  static let stampLength = 22

  private static func nonEmpty(_ value: String?) -> String? {
    guard let value, !value.isEmpty else { return nil }
    return value
  }

  /// Whether `path` (a microspace's directory) is the microspace at `location`, which is
  /// relative to the macrospace root: the same, or the path ends with `/location`. The root
  /// itself (`.`) can't be told from a path alone, so only an equal `.` matches.
  static func isLocation(_ location: String, of path: String?) -> Bool {
    guard let path, !path.isEmpty else { return false }
    if path == location { return true }
    guard location != ".", !location.isEmpty else { return false }
    return path.hasSuffix("/" + location)
  }

  private static func resolve(
    _ wanted: String, in conversations: [HarnessConversation], microspace: String?
  ) -> Name {
    let key = String(wanted.prefix(stampLength))
    let matches = conversations.filter {
      $0.stamp == wanted || String($0.stamp.prefix(stampLength)) == key
    }
    let found = matches.first { isLocation($0.location, of: microspace) } ?? matches.first
    guard let found else { return .unresolved(wanted) }
    return .conversation(found.short)
  }
}
