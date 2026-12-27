import Foundation
import MacsSharedCore

// Conversations (fx-macroharness 0.11.0, protocol.md "Listing conversations"): the
// `conversations` request and what its items carry, and `nominate` (fx-macroharness
// "Mail prompting").

/// One conversation as `conversations` lists it: a microspace's `.microspace/convos/`
/// entry, live or not.
public struct HarnessConversation: Equatable, Hashable, Sendable, Identifiable {
  /// The microspace's location, as `microspaces` gives it.
  public var location: String
  /// The directory name, `<stamp>[-<slug>]`, for an agent in the old store; for a package's
  /// agent the package's path from the microspace root (`docs/notes.md.agent`), which holds no
  /// stamp. What `start` takes as `conversation`. Use `stamp` for the stamp, never a prefix
  /// of `id`.
  public var id: String
  /// Its identity, kept across renames; an agent's summary names its conversation by it.
  /// The `id` when the harness sent none.
  public var stamp: String
  /// The short id MICA shows: the slug when named, else the stamp's time. The `id` when
  /// the harness sent none.
  public var short: String
  public var slug: String?
  /// When a session last worked on it; nil when the harness couldn't tell.
  public var lastActive: Date?
  /// When the human last spoke to it (a turn that began from a human prompt, not from mail or
  /// a restart); nil when never, or when the MICA or harness that wrote it is too old to say.
  /// Wire `last_human`, epoch seconds.
  public var lastHuman: Date?
  /// A MICA outside this harness holds it, so the harness can't start it.
  public var activeElsewhere: Bool
  /// The agent session of this harness running it, if any.
  public var session: HarnessSessionID?
  /// What it is about, when it's a file's conversation; nil for an ordinary one.
  public var about: About?
  /// The human starred it (`starred`, read from `meta.json`, fx-microprotocol 6.5.0,
  /// `docs/star-agents.md`): sent only when true, so absent (an older harness too) reads as
  /// not starred.
  public var isStarred: Bool
  /// The agent's package, `<slug>.agent/` (fx-microprotocol 6.11.0, `docs/agent-packages.md`;
  /// protocol.md "Listing conversations"), its path from the microspace root
  /// (`docs/engineer.agent`), without a trailing slash; nil for an agent in the old store, and
  /// from an older harness. Wire `package`.
  public var package: String?
  /// The agent stays awake (`stay_awake`, sent only when true; maha, item 013528): the inactive
  /// listing carries it beside `starred`, so a row can be marked. False when absent, which is
  /// also an older maha.
  public var stayAwake: Bool
  /// A package's file agent whose file is gone (`lost`; sent only when true): what
  /// `about.orphaned` was. False when absent.
  public var lost: Bool
  /// A package whose stamp another package has (`copy`; sent only when true): a copy of the
  /// folder, reached by its `id` alone; the original is the agent. It lists with no `session`.
  /// False when absent.
  public var copy: Bool
  /// A folder agent that lost a name clash (`clash`; sent only when true): it lists with no
  /// `slug` and is reached by its stamp. False when absent.
  public var clash: Bool
  /// What the agent will start with (`starts_with`, `docs/starts-with.md`), for a status line
  /// before it runs; nil when the harness sent none (an older one, an orphan, a `meta.json`
  /// that won't read).
  public var startsWith: HarnessStartsWith?
  /// The agent is on the emergency provider (`emergency`; sent only when true, from its
  /// `meta.json`). False when absent.
  public var emergency: Bool
  /// The emergency provider its microspace names (`emergency_provider`); nil when none is set.
  /// Untrusted: control characters dropped, cut to 32 (`UntrustedText`).
  public var emergencyProvider: String?
  /// A note on where the harness put the agent (`placed`); nil when none. Untrusted (see
  /// `HarnessSessionSummary.placed`).
  public var placed: String?
  /// The agent's stop mark (`stop`), which maha sends for any listed agent with one, running or
  /// not; nil when none, or from an older maha. An inactive stopped agent shows it as Stopped.
  public var stop: AgentStop?
  /// The agent's Level 3 state (`status`); nil from an older maha, or when absent. A token this
  /// build doesn't know is `.unknown`.
  public var status: AgentStatus?
  /// How many macromail messages wait for the agent (`mail`); nil when none is sent.
  public var mail: Int?
  /// The agent's role name (`role`, from its `agent.json`; the 133221 design), as sent, for any
  /// name; nil when absent, empty or `other`, and from an older maha.
  public var roleName: String?

  /// A file conversation's file, as its `meta.json` has it.
  public struct About: Equatable, Hashable, Sendable {
    /// "file" today; a kind this build doesn't know is kept as it is.
    public var kind: String
    /// The file's path in its microspace.
    public var path: String?
    /// The file is gone or moved and nothing is linked to the conversation: it's shown
    /// and readable, but nothing starts on it until it is relinked.
    public var orphaned: Bool

    public init(kind: String, path: String? = nil, orphaned: Bool = false) {
      self.kind = kind
      self.path = path
      self.orphaned = orphaned
    }
  }

  public init(
    location: String, id: String, stamp: String? = nil, short: String? = nil,
    slug: String? = nil, lastActive: Date? = nil, lastHuman: Date? = nil,
    activeElsewhere: Bool = false, session: HarnessSessionID? = nil, about: About? = nil,
    isStarred: Bool = false, package: String? = nil, lost: Bool = false, copy: Bool = false,
    clash: Bool = false, startsWith: HarnessStartsWith? = nil, emergency: Bool = false,
    emergencyProvider: String? = nil, placed: String? = nil,
    stop: AgentStop? = nil, status: AgentStatus? = nil, mail: Int? = nil, stayAwake: Bool = false,
    roleName: String? = nil
  ) {
    self.roleName = HarnessAgentRole.displayName(roleName)
    self.status = status
    self.mail = mail
    self.stop = stop
    self.emergency = emergency
    self.emergencyProvider = emergencyProvider
    self.placed = placed
    self.startsWith = startsWith
    self.isStarred = isStarred
    self.stayAwake = stayAwake
    self.package = package
    self.lost = lost
    self.copy = copy
    self.clash = clash
    self.location = location
    self.id = id
    self.stamp = stamp ?? id
    self.short = short ?? id
    self.slug = slug
    self.lastActive = lastActive
    self.lastHuman = lastHuman
    self.activeElsewhere = activeElsewhere
    self.session = session
    self.about = about
  }

  /// The listing's `about`: the old `{kind, path, orphaned}` object, or, from fx-microprotocol
  /// 8.7.0, the file's name beside the package (`notes.md`), which is a file's conversation
  /// at the package's folder and that name.
  static func about(_ object: [String: Any], package: String?) -> About? {
    if let name = object["about"] as? String, !name.isEmpty {
      let folder = package.flatMap { WorkdirTree.packageFolder(of: $0) }
      return About(kind: "file", path: folder.map { $0 + "/" + name } ?? name, orphaned: false)
    }
    guard let about = object["about"] as? [String: Any] else { return nil }
    let a = HarnessMessage.Fields(about)
    return a.string("kind").map {
      About(kind: $0, path: a.string("path"), orphaned: a.bool("orphaned") ?? false)
    }
  }

  /// A file's conversation (`about.kind` "file") on `path`.
  public func isAbout(file path: String) -> Bool { about?.kind == "file" && about?.path == path }

  /// The notice on the conversation's row (lost, copy, name clash), or nil when it has none:
  /// the summary's `packageNotice`, for an agent that is not running.
  public var packageNotice: AgentPackageNotice? {
    AgentPackageNotice(lost: lost, copy: copy, clash: clash)
  }

  /// Where the conversation shows in the tree: its row at the package's folder, as the
  /// summary's. With no package the row is at the root.
  public var row: String? {
    WorkdirTree.place(package: package)
  }

  /// The item as the harness wrote it; nil without a `location`, `id`, `stamp`, `short`
  /// and `active_elsewhere` (always sent). `slug`, `last_active`, `last_human`, `session`,
  /// `about`, `package` and `starts_with` are sent only when there is one, so they stay optional, and
  /// `starred`, `stay_awake`, `lost`, `copy` and `clash` only when true.
  init?(object: [String: Any]) {
    let f = HarnessMessage.Fields(object)
    guard let location = f.string("location"), let id = f.string("id"),
      let stamp = f.string("stamp"), let short = f.string("short"),
      let activeElsewhere = f.bool("active_elsewhere")
    else { return nil }
    self.init(
      location: location, id: id, stamp: stamp, short: short,
      slug: f.string("slug").flatMap { $0.isEmpty ? nil : $0 },
      lastActive: (object["last_active"] as? NSNumber).map {
        Date(timeIntervalSince1970: $0.doubleValue)
      },
      lastHuman: (object["last_human"] as? NSNumber).map {
        Date(timeIntervalSince1970: $0.doubleValue)
      },
      activeElsewhere: activeElsewhere, session: f.string("session"),
      about: Self.about(object, package: f.string("package")),
      isStarred: f.bool("starred") ?? false,
      package: f.string("package").flatMap { $0.isEmpty ? nil : $0 },
      lost: f.bool("lost") ?? false, copy: f.bool("copy") ?? false,
      clash: f.bool("clash") ?? false, startsWith: HarnessStartsWith.from(object),
      emergency: f.bool("emergency") ?? false,
      emergencyProvider: UntrustedText.display(f.string("emergency_provider")),
      placed: HarnessPlacedNote.from(object), stop: AgentStop.from(object),
      status: AgentStatus.from(object), mail: f.int("mail"),
      stayAwake: f.bool("stay_awake") ?? false, roleName: f.string("role"))
  }
}

extension HarnessConversation {
  /// Whether `self` ranks before `other` as "the one most recently spoken to": a conversation
  /// with a `lastHuman` ranks above every one without, the newer `lastHuman` first; those
  /// without rank by `lastActive`, the newer first, a nil last. Equal dates rank neither way.
  /// Pure, so a client ranks conversations from several paired Macs' lists in one array.
  public func isSpokenToMoreRecently(than other: HarnessConversation) -> Bool {
    switch (lastHuman, other.lastHuman) {
    case (let a?, let b?): return a > b
    case (_?, nil): return true
    case (nil, _?): return false
    case (nil, nil):
      switch (lastActive, other.lastActive) {
      case (let a?, let b?): return a > b
      case (_?, nil): return true
      default: return false
      }
    }
  }

  /// The conversation with `stamp` that is not a `copy`: a copy has its original's stamp, so a
  /// lookup by stamp must skip it. The first of any that match; nil for none.
  public static func original<S: Sequence>(
    withStamp stamp: String, in items: S
  ) -> HarnessConversation? where S.Element == HarnessConversation {
    items.first { $0.stamp == stamp && !$0.copy }
  }

  /// The conversation most recently spoken to (see `isSpokenToMoreRecently(than:)`); the
  /// first of any that tie; nil for none.
  public static func mostRecentlySpokenTo<S: Sequence>(
    _ items: S
  ) -> HarnessConversation? where S.Element == HarnessConversation {
    var best: HarnessConversation?
    for item in items where best.map({ item.isSpokenToMoreRecently(than: $0) }) ?? true {
      best = item
    }
    return best
  }

  /// `items` ranked most recently spoken to first; those that tie keep their order.
  public static func rankedBySpokenTo<S: Sequence>(
    _ items: S
  ) -> [HarnessConversation] where S.Element == HarnessConversation {
    items.enumerated().sorted {
      $0.element.isSpokenToMoreRecently(than: $1.element)
        || (!$1.element.isSpokenToMoreRecently(than: $0.element) && $0.offset < $1.offset)
    }.map(\.element)
  }
}

/// A typed call the harness refused, or couldn't answer: `message` is for a human.
public struct HarnessCallFailure: Error, Equatable, Sendable {
  public var message: String
  /// The refusal's `reason`: the optional kebab-case code (e.g. `file-has-conversation`)
  /// a harness adds to an `error` so a client can act on the kind of refusal rather than
  /// read the words. Nil when the harness sent none, or the failure wasn't a refusal (a
  /// transport that is gone, a reply of the wrong kind). A code this build doesn't know
  /// is kept as it came: match on the codes you handle, and show `message` for the rest.
  public var reason: String?
  /// With `file-has-agent` (fx-microprotocol 8.7.0), the stamp of the agent the file already
  /// has, so a client can offer to detach it; nil otherwise.
  public var agent: String?

  public init(message: String, reason: String? = nil, agent: String? = nil) {
    self.message = message
    self.reason = reason
    self.agent = agent
  }
}

extension HarnessClient {
  /// The conversations of the microspace at `location`, or of every microspace when nil,
  /// newest first (each microspace's, in `microspaces`' order). The harness reads them
  /// afresh for each call and tells of no change, so ask again when the list shows, after
  /// a `session-ended`, and after a `session-updated` whose conversation changed. A
  /// location that isn't a microspace is refused, and comes back as a failure with the
  /// harness's text.
  public func conversations(
    location: String? = nil
  ) async -> Result<[HarnessConversation], HarnessCallFailure> {
    switch await request(.conversations(location: location)) {
    case .conversations(_, let items): return .success(items)
    case .error(_, _, let message, let reason):
      return .failure(HarnessCallFailure(message: message, reason: reason))
    default:
      return .failure(HarnessCallFailure(message: "unexpected answer to conversations"))
    }
  }

  /// Makes `conversation` (its id or stamp) the mail recipient of the microspace at
  /// `location`, until another is nominated; returns its full id. Refused for a location
  /// with no mail, a conversation it doesn't have, or in an anonymous harness.
  public func nominate(
    conversation: String, location: String
  ) async -> Result<String, HarnessCallFailure> {
    switch await request(.nominate(conversation: conversation, location: location)) {
    case .nominated(_, _, let conversation): return .success(conversation)
    case .error(_, _, let message, let reason):
      return .failure(HarnessCallFailure(message: message, reason: reason))
    default: return .failure(HarnessCallFailure(message: "unexpected answer to nominate"))
    }
  }

  /// Deletes `conversation` (its id, stamp, or a unique prefix of either) of the
  /// microspace at `location`; a session running it is stopped first. Returns what the
  /// harness deleted. No broadcast tells the others: ask `conversations` again.
  public func deleteConversation(
    conversation: String, location: String
  ) async -> Result<HarnessConversationRemoval, HarnessCallFailure> {
    switch await request(.deleteConversation(conversation: conversation, location: location)) {
    case .conversationRemoved(_, let location, let conversation, let cleared, let bin):
      return .success(
        HarnessConversationRemoval(
          location: location, conversation: conversation, mailRecipientCleared: cleared,
          bin: bin))
    case .error(_, _, let message, let reason):
      return .failure(HarnessCallFailure(message: message, reason: reason))
    default:
      return .failure(HarnessCallFailure(message: "unexpected answer to delete-conversation"))
    }
  }
}

extension HarnessClient {
  /// Archives the inactive agent `conversation` (its id, stamp, or a unique prefix or slug)
  /// of the microspace at `location`. Fails, with nothing sent, when the hub doesn't offer it
  /// (`canArchiveAgents`); the harness's refusal (running here, held elsewhere, a copy, being
  /// archived) is a failure with its text. No broadcast tells the others: ask `conversations`
  /// again.
  public func archiveConversation(
    conversation: String, location: String
  ) async -> Result<HarnessConversationArchive, HarnessCallFailure> {
    guard canArchiveAgents else {
      return .failure(HarnessCallFailure(message: "the hub does not offer archive-conversation"))
    }
    switch await request(.archiveConversation(conversation: conversation, location: location)) {
    case .conversationArchived(_, let location, let conversation, let archived, let cleared):
      return .success(
        HarnessConversationArchive(
          location: location, conversation: conversation, archived: archived,
          mailRecipientCleared: cleared))
    case .error(_, _, let message, let reason):
      return .failure(HarnessCallFailure(message: message, reason: reason))
    default:
      return .failure(HarnessCallFailure(message: "unexpected answer to archive-conversation"))
    }
  }
}

extension HarnessClient {
  /// Renames `conversation` (a stamp, which is stable, or a directory name) of the
  /// microspace at `location` to `name`. Fails, with nothing sent, when the hub doesn't
  /// offer it (`canRenameAgents`); the harness's refusal (a name another conversation has, a
  /// conversation another harness holds, a running agent whose MICA is too old) is a failure
  /// with its text. When `pending` the rename is under way for a running agent: the summary's
  /// `title` changes when MICA announces it. Key anything stored per agent by the stamp, not
  /// the directory name this changes.
  public func renameConversation(
    conversation: String, location: String, name: String
  ) async -> Result<HarnessConversationRename, HarnessCallFailure> {
    guard canRenameAgents else {
      return .failure(HarnessCallFailure(message: "the hub does not offer rename-conversation"))
    }
    switch await request(
      .renameConversation(conversation: conversation, location: location, name: name))
    {
    case .conversationRenamed(_, let location, let was, let renamed, let stamp, let pending):
      return .success(
        HarnessConversationRename(
          location: location, conversation: was, renamed: renamed, stamp: stamp,
          pending: pending))
    case .error(_, _, let message, let reason):
      return .failure(HarnessCallFailure(message: message, reason: reason))
    default:
      return .failure(HarnessCallFailure(message: "unexpected answer to rename-conversation"))
    }
  }
}

/// What `rename-conversation` did.
public struct HarnessConversationRename: Equatable, Sendable {
  public var location: String
  /// The directory name before the rename.
  public var conversation: String
  /// The directory name now; empty while `pending`.
  public var renamed: String
  /// The conversation's stamp, which a rename leaves alone: the key for anything per agent.
  public var stamp: String
  /// A running agent's MICA has yet to answer: the name changes when it announces it.
  public var pending: Bool

  public init(
    location: String, conversation: String, renamed: String, stamp: String, pending: Bool = false
  ) {
    self.location = location
    self.conversation = conversation
    self.renamed = renamed
    self.stamp = stamp
    self.pending = pending
  }
}

/// What `archive-conversation` did.
public struct HarnessConversationArchive: Equatable, Sendable {
  public var location: String
  /// The id the request resolved to.
  public var conversation: String
  /// Where the agent went, from the microspace root (`z_archive/tabs.agent`).
  public var archived: String
  /// The microspace's mail recipient named it and was cleared too.
  public var mailRecipientCleared: Bool

  public init(
    location: String, conversation: String, archived: String, mailRecipientCleared: Bool = false
  ) {
    self.location = location
    self.conversation = conversation
    self.archived = archived
    self.mailRecipientCleared = mailRecipientCleared
  }
}

/// What `delete-conversation` removed.
public struct HarnessConversationRemoval: Equatable, Sendable {
  public var location: String
  /// The directory name deleted, which a prefix in the request may have named in part.
  public var conversation: String
  /// The microspace's mail recipient named it and was cleared too.
  public var mailRecipientCleared: Bool
  /// Where MICA put it in the Bin; nil when it was removed for good: the dialog promises
  /// Put Back only when this is set.
  public var bin: String?

  public init(
    location: String, conversation: String, mailRecipientCleared: Bool = false,
    bin: String? = nil
  ) {
    self.location = location
    self.conversation = conversation
    self.mailRecipientCleared = mailRecipientCleared
    self.bin = bin
  }
}
