#if canImport(Observation)
  import Foundation
  import Observation

  /// The harness's conversations as a front end holds them (code split D, piece 4): the
  /// last list it was given, when to ask for another, and which conversations it knows
  /// are gone. The harness has no broadcast for a change, so the list is asked for again
  /// at the moments that make it stale; this holds those rules, so the Mac and the phone
  /// keep the same ones.
  ///
  /// - **When to ask:** `refresh()` when a screen shows the list and on pull to refresh,
  ///   and once after each (re)connect; `sessionEnded()` and
  ///   `sessionUpdated(conversationBefore:now:)` for a session that ended or moved to
  ///   another conversation. Those two ask only once there is a list to be stale.
  /// - **Only the latest reply counts:** each `refresh()` supersedes the earlier ones, so a
  ///   slow reply that arrives after a newer one is dropped. A failure (an `error`
  ///   included) keeps the last list.
  /// - **Deleted:** a conversation MICA deleted while a session ran it
  ///   (`conversation-deleted`) is hidden at once, and a `delete(...)` of this front end's
  ///   own too, until a list that no longer holds it arrives.
  ///
  /// It knows no session list: `inactive(excluding:)` takes the stamps the front end's
  /// live agent sessions run now.
  @MainActor
  @Observable
  public final class HarnessConversationList {
    /// Every microspace's conversations, live or not, as the last list gave them; nil until
    /// one comes. Not the same as empty: a harness with none gives `[]`.
    public private(set) var items: [HarnessConversation]?

    /// The harness to ask: the front end's current client, nil while it has none (the
    /// asking then does nothing).
    @ObservationIgnored private let client: @MainActor () -> HarnessClient?
    /// Bumped for each request sent: only the latest one's reply is taken.
    @ObservationIgnored private var asked = 0
    /// Stamps known deleted, kept out of the inactive ones until a list no longer has them.
    @ObservationIgnored private var deleted: Set<String> = []

    /// `client` says which harness client to ask each time.
    public init(client: @escaping @MainActor () -> HarnessClient?) {
      self.client = client
    }

    // MARK: Asking

    /// Asks for the list again, and takes the reply unless a later `refresh()` has been
    /// sent since (or the call failed). Returns whether the list was replaced.
    @discardableResult
    public func refresh() async -> Bool {
      guard let client = client() else { return false }
      asked += 1
      let mine = asked
      let result = await client.conversations()
      guard mine == asked, case .success(let list) = result else { return false }
      deleted.formIntersection(list.map(\.stamp))
      items = list
      return true
    }

    /// The list may be stale: asks again, but only if there is one to be stale.
    public func changed() {
      guard items != nil else { return }
      Task { await refresh() }
    }

    /// An agent session ended: it may have been the conversation's last.
    public func sessionEnded() { changed() }

    /// A session's summary changed: `conversationBefore` is the stamp it named before, and
    /// `now` the one it names now. One that moved to another conversation (a
    /// `/switch-convo`, a new one) left the last one inactive.
    public func sessionUpdated(conversationBefore: String?, now: String?) {
      if let now, now != conversationBefore { changed() }
    }

    // MARK: Deleting

    /// MICA deleted the conversation `stamp` in a running session (`conversation-deleted`):
    /// it is gone from the inactive ones now, and from the list once a list says so.
    public func wasDeleted(stamp: String) {
      deleted.insert(stamp)
    }

    /// Deletes `conversation` (its id, stamp, or a unique prefix of either) of the
    /// microspace at `location` (a session running it is stopped first). On success it is
    /// hidden at once and the list is asked for again; a refusal comes back as it is.
    public func delete(
      conversation: String, location: String
    ) async -> Result<HarnessConversationRemoval, HarnessCallFailure> {
      guard let client = client() else {
        return .failure(HarnessCallFailure(message: HarnessClient.goneMessage))
      }
      let result = await client.deleteConversation(conversation: conversation, location: location)
      if case .success(let removed) = result {
        hide(location: removed.location, conversation: removed.conversation)
      }
      return result
    }

    /// Hides the conversation `conversation` of `location` at once, by its stamp, and asks
    /// again: the part of a delete and an archive that is the same.
    private func hide(location: String, conversation: String) {
      let gone = items?.first { $0.location == location && $0.id == conversation }
      if let gone { deleted.insert(gone.stamp) }
      items?.removeAll { $0.location == location && $0.id == conversation }
      changed()
    }

    // MARK: Archiving

    /// Archives the inactive agent `conversation` of the microspace at `location`
    /// (`HarnessClient.archiveConversation`; check `canArchiveAgents` first). On success it is
    /// hidden at once, as a deleted one is, and the list is asked for again; a refusal comes
    /// back as it is and changes nothing.
    public func archive(
      conversation: String, location: String
    ) async -> Result<HarnessConversationArchive, HarnessCallFailure> {
      guard let client = client() else {
        return .failure(HarnessCallFailure(message: HarnessClient.goneMessage))
      }
      let result = await client.archiveConversation(conversation: conversation, location: location)
      if case .success(let done) = result {
        hide(location: done.location, conversation: done.conversation)
      }
      return result
    }

    // MARK: Renaming

    /// Renames `conversation` (a stamp, or a directory name) of the microspace at `location`
    /// to `name` (`HarnessClient.renameConversation`; check `canRenameAgents` first). On
    /// success the list is asked for again (`changed()`), so an inactive row shows its new
    /// name; a running agent's row retitles by the summary's `title` when MICA announces it,
    /// so a `pending` rename needs nothing more. A refusal comes back as it is and changes
    /// nothing. The stamp is the same after a rename: key anything per agent by it.
    public func rename(
      conversation: String, location: String, name: String
    ) async -> Result<HarnessConversationRename, HarnessCallFailure> {
      guard let client = client() else {
        return .failure(HarnessCallFailure(message: HarnessClient.goneMessage))
      }
      let result = await client.renameConversation(
        conversation: conversation, location: location, name: name)
      if case .success = result { changed() }
      return result
    }

    /// Forgets the list and what it knew of deletions (a different harness).
    public func clear() {
      asked += 1  // an answer in flight is not for this harness
      items = nil
      deleted = []
    }

    // MARK: Reading

    /// The conversations no session runs, in the list's order (newest first within each
    /// microspace): those the list gave with no `session`, less any whose stamp is in
    /// `live` (the conversations the front end's agent sessions name now, as the list can
    /// be behind) and any known deleted.
    public func inactive(excluding live: Set<String> = []) -> [HarnessConversation] {
      (items ?? []).filter {
        $0.session == nil && !live.contains($0.stamp) && !deleted.contains($0.stamp)
      }
    }

    /// When a session last worked on the conversation `stamp`; nil when unknown.
    public func lastActive(stamp: String) -> Date? {
      items?.first { $0.stamp == stamp }?.lastActive
    }
  }
#endif
