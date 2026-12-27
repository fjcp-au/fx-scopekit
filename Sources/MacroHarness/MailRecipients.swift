import Foundation
import MamaProtocol

/// One agent row under a microspace in the macromail list: who can read its mail, how much
/// is waiting for them, and whether they are its receiver (6.22.0).
public struct MailRecipientRow: Equatable, Sendable, Identifiable {
  /// `CODE/NAME` (`arch/comms`); `CODE/(recipient)` for mail with no conversation to go to.
  public var display: MailAddressDisplay
  /// The inbox messages that route to it.
  public var unread: Int
  /// It is the microspace's receiver: mail naming no conversation goes to it.
  public var isReceiver: Bool
  /// An agent session of this harness runs it now; false for a conversation shown only
  /// because mail waits for it (greyed).
  public var live: Bool
  /// Its conversation's stamp; nil for the `(recipient)` row.
  public var stamp: String?

  public var id: String { stamp ?? "(recipient)" }

  public init(
    display: MailAddressDisplay, unread: Int = 0, isReceiver: Bool = false, live: Bool = false,
    stamp: String? = nil
  ) {
    self.display = display
    self.unread = unread
    self.isReceiver = isReceiver
    self.live = live
    self.stamp = stamp
  }
}

/// The agent rows under each microspace of the macromail list: every live agent (folder
/// and file) with its unread count, the receiver marked, and any inactive conversation
/// that has mail waiting, greyed. Pure: the microboxes (the mover's `microboxes` report)
/// and the full list of conversations (the `conversations` request with no `location`)
/// are the inputs.
///
/// Routing, which only follows what a client can see:
/// - a message counts for its `toConversation` when that is one of the microspace's
///   conversations;
/// - else for the box's `recipient` conversation;
/// - else for a `CODE/(recipient)` row (maha's last-resort routing to the live or newest
///   agent isn't visible to a client).
///
/// Rows sort the receiver first, then by name. A microspace's conversations are those whose
/// `location` the box's path ends with; the macrospace's own root (location `.`) can't be
/// told from a path alone, so pass `macrospaceRoot` for it.
///
/// ```swift
/// let rows = MailRecipients.rows(for: box, conversations: list.items ?? [])
/// ```
public enum MailRecipients {
  /// `box`'s rows.
  public static func rows(
    for box: Microbox, conversations: [HarnessConversation], macrospaceRoot: String? = nil
  ) -> [MailRecipientRow] {
    let code = box.address ?? ""
    let own = conversations.filter { isIn(box.path, $0, root: macrospaceRoot) }
    func find(_ id: String?) -> HarnessConversation? {
      guard let id, !id.isEmpty else { return nil }
      let key = String(id.prefix(MailAddressDisplay.stampLength))
      return own.first {
        $0.stamp == id || String($0.stamp.prefix(MailAddressDisplay.stampLength)) == key
      }
    }
    let receiver = find(box.recipient)

    var counts: [String: Int] = [:]
    var unrouted = 0
    for message in box.inboxMessages {
      if let named = find(message.toConversation) {
        counts[named.stamp, default: 0] += 1
      } else if let receiver {
        counts[receiver.stamp, default: 0] += 1
      } else {
        unrouted += 1
      }
    }

    var rows: [MailRecipientRow] = own.compactMap { conversation in
      let unread = counts[conversation.stamp] ?? 0
      let live = conversation.session != nil
      guard live || unread > 0 else { return nil }
      return MailRecipientRow(
        display: MailAddressDisplay(code: code, name: .conversation(conversation.short)),
        unread: unread, isReceiver: conversation.stamp == receiver?.stamp, live: live,
        stamp: conversation.stamp)
    }
    if unrouted > 0 {
      rows.append(
        MailRecipientRow(
          display: MailAddressDisplay(code: code, name: .receiver), unread: unrouted,
          isReceiver: true))
    }
    return rows.sorted { a, b in
      if a.isReceiver != b.isReceiver { return a.isReceiver }
      let (x, y) = (a.display.nameText ?? "", b.display.nameText ?? "")
      let (lx, ly) = (x.lowercased(), y.lowercased())
      return lx == ly ? x < y : lx < ly
    }
  }

  /// Every box's rows, by the box's `path`.
  public static func rows(
    boxes: [Microbox], conversations: [HarnessConversation], macrospaceRoot: String? = nil
  ) -> [String: [MailRecipientRow]] {
    Dictionary(
      boxes.map {
        ($0.path, rows(for: $0, conversations: conversations, macrospaceRoot: macrospaceRoot))
      },
      uniquingKeysWith: { first, _ in first })
  }

  private static func isIn(_ path: String, _ conversation: HarnessConversation, root: String?)
    -> Bool
  {
    if conversation.location == "." {
      guard let root else { return false }
      return path == root
    }
    // With the root known the match is exact; without it, the path's suffix.
    if let root { return path == root + "/" + conversation.location }
    return MailAddressDisplay.isLocation(conversation.location, of: path)
  }
}
