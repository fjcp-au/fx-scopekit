import Foundation

extension HarnessSessionSummary {
  /// Whether two summaries differ in what a row's status reads: the state, the activity,
  /// the gate, the paused label and whether it runs.
  public static func statusDiffers(_ old: HarnessSessionSummary?, _ new: HarnessSessionSummary?)
    -> Bool
  {
    old?.state != new?.state || old?.activity != new?.activity || old?.gate != new?.gate
      || old?.paused != new?.paused || old?.running != new?.running
  }
}

/// What tells one session from another that was given the same id: a harness numbers its
/// sessions from `s1` each time it starts, so after one is relaunched an id a front end
/// knew can name another session.
public struct HarnessSessionIdentity: Equatable, Sendable {
  public var kind: String
  public var location: String
  public var conversation: String?
  /// A viewer's file.
  public var path: String?

  public init(kind: String, location: String, conversation: String? = nil, path: String? = nil)
  {
    self.kind = kind
    self.location = location
    self.conversation = conversation
    self.path = path
  }

  public init(_ info: HarnessSessionInfo) {
    self.init(
      kind: info.kind, location: info.location, conversation: info.summary?.conversation,
      path: info.summary?.path)
  }

  /// Whether `now` is another session than this one. A conversation not yet known (MICA
  /// starting up) can't say, and neither can a viewer's file not yet summarised.
  public func differs(from now: HarnessSessionIdentity) -> Bool {
    kind != now.kind || location != now.location
      || (conversation != nil && conversation != now.conversation)
      || (path != nil && path != now.path)
  }
}

/// The first `list` reply of a new client, set against what the front end held before it
/// (`HarnessSessionRegistry.streamOpened(resumed:)`): an id held may name another session
/// now, and what the front end keeps by session id (a watch, a transcript) is only good
/// for one this confirms.
public struct HarnessFirstList: Equatable, Sendable {
  /// What each session the registry held named, when the stream opened.
  public let before: [HarnessSessionID: HarnessSessionIdentity]
  /// What each session listed names now.
  public let now: [HarnessSessionID: HarnessSessionIdentity]
  /// The sessions this front end started since the stream opened: the new harness's own,
  /// which `before` can't speak for.
  public let startedSince: Set<HarnessSessionID>

  /// The session as the list names it; nil when it isn't listed.
  public func listed(_ session: HarnessSessionID) -> HarnessSessionIdentity? { now[session] }

  /// Whether the list confirms what was held under `session`: it is listed, and not as
  /// another session than the one held (one the registry held nothing about is confirmed
  /// by being listed). A session this front end started since is the new harness's.
  public func confirms(_ session: HarnessSessionID) -> Bool {
    if startedSince.contains(session) { return true }
    guard let listed = now[session] else { return false }
    return before[session]?.differs(from: listed) != true
  }
}

/// How a `list` the registry asked for went.
public struct HarnessListOutcome: Equatable, Sendable {
  /// Whether a reply was taken: false when the list failed, the harness was gone, or the
  /// registry was reset while it was out.
  public let listed: Bool
  /// Set on the reply that settled a new client's held sessions (once per new stream).
  public let first: HarnessFirstList?
}

/// What a session message did to the registry, for the front end to act on.
public enum HarnessSessionEvent: Equatable, Sendable {
  /// The `hello`: the kinds, the version and the root are known.
  case hello
  /// A `session-started`, of a kind the registry takes.
  case started(HarnessSessionInfo)
  /// A `session-updated`; `conversationBefore` is the stamp the session had before it.
  case updated(
    session: HarnessSessionID, summary: HarnessSessionSummary, conversationBefore: String?)
  /// A `session-ending`. `before` is the session as the registry held it, with its last
  /// summary (nil if it held none, or not of a kind it takes). `successor` is the session
  /// that replaces it in a `/restart` (the end reason's `replaced_by`).
  case ending(
    session: HarnessSessionID, reason: HarnessEndReason, before: HarnessSessionInfo?,
    successor: HarnessSessionID?)
  /// A `session-ended`; the fields are as for `ending`.
  case ended(
    session: HarnessSessionID, reason: HarnessEndReason, code: Int32?,
    before: HarnessSessionInfo?, successor: HarnessSessionID?)
}

#if canImport(Observation)
  import Observation

  /// The sessions of a harness as a front end holds them (code split D, piece 7): the
  /// `list` reply and the broadcasts (`session-started`, `-updated`, `-ending`, `-ended`)
  /// merged once, with the rules both apps kept in their own copies.
  ///
  /// - **A `list` races the broadcasts:** its reply is a snapshot from before whatever came
  ///   while it was out, and can arrive after it. What started, or changed its summary, in
  ///   that time is laid over the reply.
  /// - **A session that ended stays gone:** ids aren't reused within one harness, so a
  ///   reply (or a broadcast) can't bring an ended session back. A new client's stream may
  ///   be another harness, so it forgets the ended ones.
  /// - **A new client's first reply is checked** against what the registry held when the
  ///   stream opened (`HarnessFirstList`), since an id may name another session now.
  /// - **A `/restart`** is a handover: the old session's end names its successor
  ///   (`handovers`, and `successor` on the event).
  /// - **Starts in flight:** a front end that starts a session counts it
  ///   (`beginStart()`/`endStart()`), and the session's traffic that comes before the
  ///   `started` reply is held for the front end to take (`hold(_:)`, `takeHeld(for:)`).
  ///
  /// The app feeds it the session messages (`receive(_:)`) and the stream's opening
  /// (`streamOpened(resumed:)`), and asks for a list with `refresh()`; what it keeps by
  /// session id on top (watches, handles, focus) stays its own.
  @MainActor
  @Observable
  public final class HarnessSessionRegistry {
    /// The sessions of the kinds it takes, in the order of the last list, then as they
    /// started; each with its latest summary.
    public private(set) var sessions: [HarnessSessionInfo] = []
    /// When this front end saw each session start, or its status change (`statusDiffers`):
    /// the harness sends no time of its own. A session first seen in a list has none.
    public private(set) var statusSeen: [HarnessSessionID: Date] = [:]
    /// The session kinds the harness can start, from its `hello`.
    public private(set) var kinds: [String] = []
    /// The harness's build, from its `hello`.
    public private(set) var version: String?
    /// The harness's root, from its `hello` (empty for an anonymous one's).
    public private(set) var root: String?
    /// The sessions a `/restart` replaced, by the old id, so a screen moves to the new
    /// session instead of ending. Cleared when a new client's stream opens.
    public private(set) var handovers: [HarnessSessionID: HarnessSessionID] = [:]
    /// Whether a `list` reply has come since the stream last opened.
    public private(set) var listedSinceOpen = false
    /// The sessions between their `session-ending` and `session-ended`: still running down.
    public private(set) var ending: Set<HarnessSessionID> = []

    /// Which kinds the registry takes, from `list` and `session-started`; the others are
    /// left out. Default: all.
    @ObservationIgnored public var takes: (String) -> Bool = { _ in true }
    /// Told after each change to what the registry holds.
    @ObservationIgnored public var onChange: (@MainActor () -> Void)?
    /// The clock `statusSeen` is read from; tests set their own.
    @ObservationIgnored public var now: () -> Date = Date.init

    @ObservationIgnored private let client: @MainActor () -> HarnessClient?
    /// The sessions that have ended in this harness's life.
    @ObservationIgnored private var gone: Set<HarnessSessionID> = []
    /// `list`s sent and not answered; while any is out, what the broadcasts change is kept.
    @ObservationIgnored private var listsInFlight = 0
    @ObservationIgnored private var changed = ListChanges()
    /// What each session id named when a new client's stream opened, until a reply
    /// confirms it; nil once confirmed.
    @ObservationIgnored private var unconfirmed: [HarnessSessionID: HarnessSessionIdentity]?
    @ObservationIgnored private var startedSince: Set<HarnessSessionID> = []
    @ObservationIgnored private var startsInFlight = 0
    @ObservationIgnored private var heldTraffic: [HarnessSessionID: [HarnessMessage]] = [:]
    /// Bumped by `reset()`: a reply from before it is dropped.
    @ObservationIgnored private var generation = 0
    /// Where each session sits in `sessions`: a lookup cache, checked on every use and
    /// rebuilt when stale, so `info` and `summary` don't scan the list.
    @ObservationIgnored private var indexByID: [HarnessSessionID: Int] = [:]

    private struct ListChanges {
      var started: [HarnessSessionInfo] = []
      var summaries: [HarnessSessionID: HarnessSessionSummary] = [:]
    }

    /// `client` says which harness client to ask each time (nil when there is none).
    public init(client: @escaping @MainActor () -> HarnessClient?) {
      self.client = client
    }

    // MARK: Reading

    /// The session, if the registry holds it.
    public func info(_ session: HarnessSessionID) -> HarnessSessionInfo? {
      index(of: session).map { sessions[$0] }
    }

    /// The session's place in `sessions`, from the cache when it still holds.
    private func index(of session: HarnessSessionID) -> Int? {
      if let at = indexByID[session], sessions.indices.contains(at),
        sessions[at].session == session
      {
        return at
      }
      indexByID = Dictionary(
        sessions.enumerated().map { ($0.element.session, $0.offset) },
        uniquingKeysWith: { first, _ in first })
      return indexByID[session]
    }

    /// The session's latest summary.
    public func summary(_ session: HarnessSessionID) -> HarnessSessionSummary? {
      info(session)?.summary
    }

    public func contains(_ session: HarnessSessionID) -> Bool { info(session) != nil }

    /// Whether the session has ended in this harness's life.
    public func hasEnded(_ session: HarnessSessionID) -> Bool { gone.contains(session) }

    /// Whether the harness can start a session of `kind` (its `hello` listed it).
    public func offers(_ kind: String) -> Bool { kinds.contains(kind) }

    /// Whether the harness can start an editor session: an older hub's `hello` doesn't list
    /// the kind, and the front end keeps its editor row greyed.
    public var offersEditors: Bool { offers(HarnessKind.editor) }

    /// Whether the harness can start a viewer session.
    public var offersViewers: Bool { offers(HarnessKind.viewer) }

    // MARK: Feeding

    /// Takes a message if it is one the registry holds state for: the `hello` and the four
    /// session broadcasts. Returns what it did, nil for any other message (and for a
    /// started session of a kind it doesn't take). Check `HarnessClient.speaks` before
    /// feeding a `hello`.
    @discardableResult
    public func receive(_ message: HarnessMessage) -> HarnessSessionEvent? {
      switch message {
      case .hello(_, let version, let kinds, let root, _):
        let changed = self.kinds != kinds || self.version != version || self.root != root
        self.version = version
        self.kinds = kinds
        self.root = root
        if changed { onChange?() }
        return .hello
      case .sessionStarted(let session, let kind, let location, let summary):
        guard takes(kind) else { return nil }
        return started(session, kind: kind, location: location, summary: summary)
      case .sessionUpdated(let session, let summary):
        return updated(session, summary)
      case .sessionEnding(let session, let reason):
        let (before, successor) = end(session, reason)
        ending.insert(session)
        return .ending(session: session, reason: reason, before: before, successor: successor)
      case .sessionEnded(let session, let reason, let code):
        let (before, successor) = end(session, reason)
        ending.remove(session)
        return .ended(
          session: session, reason: reason, code: code, before: before, successor: successor)
      default:
        return nil
      }
    }

    private func started(
      _ session: HarnessSessionID, kind: String, location: String,
      summary: HarnessSessionSummary?
    ) -> HarnessSessionEvent {
      ending.remove(session)
      gone.remove(session)
      let info = HarnessSessionInfo(
        session: session, kind: kind, location: location, watchers: 0, summary: summary)
      // One listed already stays as it is (it may hold the pid), unless the id named
      // another session (the last harness's, before the first list reply).
      if let index = sessions.firstIndex(where: { $0.session == session }) {
        if sessions[index].kind != kind || sessions[index].location != location {
          sessions[index] = info
        } else if let summary {
          sessions[index].summary = summary
        }
      } else {
        sessions.append(info)
      }
      statusSeen[session] = now()
      if listsInFlight > 0 { changed.started.append(info) }
      onChange?()
      return .started(info)
    }

    private func updated(
      _ session: HarnessSessionID, _ summary: HarnessSessionSummary
    ) -> HarnessSessionEvent {
      let before = info(session)?.summary
      if let at = index(of: session) {
        // An equal summary is no change: no write, so no reader redraws, and no `onChange`.
        if before != summary {
          if HarnessSessionSummary.statusDiffers(before, summary) { statusSeen[session] = now() }
          sessions[at].summary = summary
          onChange?()
        }
      }
      if listsInFlight > 0 { changed.summaries[session] = summary }
      return .updated(session: session, summary: summary, conversationBefore: before?.conversation)
    }

    /// A session's end (`session-ending` or `session-ended`): it is gone for good, and
    /// what the registry held of it goes. Returns what it held, and the successor of a
    /// `/restart`.
    private func end(
      _ session: HarnessSessionID, _ reason: HarnessEndReason
    ) -> (HarnessSessionInfo?, HarnessSessionID?) {
      let before = info(session)
      gone.insert(session)
      var successor: HarnessSessionID?
      if reason.isReplaced, let next = reason.replacedBy, next != session {
        successor = next
        handovers[session] = next
      }
      sessions.removeAll { $0.session == session }
      statusSeen[session] = nil
      heldTraffic[session] = nil
      onChange?()
      return (before, successor)
    }

    // MARK: Lists

    /// A client's stream has opened. A new client (not `resumed`) may be on another
    /// harness: it forgets the ended sessions, the handovers and the held traffic, and
    /// keeps what each session id named until the first `list` reply confirms it. Either
    /// way a `list` is asked for at once, so the broadcasts that follow are kept against
    /// its reply. Returns the task asking, whose value says how it went.
    @discardableResult
    public func streamOpened(resumed: Bool) -> Task<HarnessListOutcome, Never> {
      listedSinceOpen = false
      if !resumed {
        handovers = [:]
        heldTraffic = [:]
        gone = []
        if unconfirmed == nil {
          var known: [HarnessSessionID: HarnessSessionIdentity] = [:]
          for info in sessions { known[info.session] = HarnessSessionIdentity(info) }
          unconfirmed = known
          startedSince = []
        }
      }
      listsInFlight += 1
      return Task { await finishList() }
    }

    /// Asks for every session again, with their summaries, and takes the reply under the
    /// broadcasts that overtook it.
    @discardableResult
    public func refresh() async -> HarnessListOutcome {
      listsInFlight += 1
      return await finishList()
    }

    private func finishList() async -> HarnessListOutcome {
      let mine = generation
      let reply = await client()?.sessions()
      guard mine == generation else { return HarnessListOutcome(listed: false, first: nil) }
      listsInFlight -= 1
      let changes = changed
      if listsInFlight == 0 { changed = ListChanges() }
      guard case .success(let list)? = reply else {
        return HarnessListOutcome(listed: false, first: nil)
      }

      var fresh = list.filter { takes($0.kind) && !gone.contains($0.session) }
      for info in changes.started
      where !gone.contains(info.session) && !fresh.contains(where: { $0.session == info.session }) {
        fresh.append(info)
      }
      for (session, summary) in changes.summaries where !gone.contains(session) {
        if let index = fresh.firstIndex(where: { $0.session == session }) {
          fresh[index].summary = summary
        }
      }

      // What was held and the list doesn't confirm is no longer known: its summary and
      // its time are dropped, so the new session's don't read as changes of the old one's.
      var held: [HarnessSessionID: HarnessSessionInfo] = [:]
      for info in sessions { held[info.session] = info }
      var first: HarnessFirstList?
      if let before = unconfirmed {
        unconfirmed = nil
        var named: [HarnessSessionID: HarnessSessionIdentity] = [:]
        for info in fresh { named[info.session] = HarnessSessionIdentity(info) }
        let outcome = HarnessFirstList(before: before, now: named, startedSince: startedSince)
        for session in Set(held.keys).union(statusSeen.keys) where !outcome.confirms(session) {
          held[session] = nil
          statusSeen[session] = nil
        }
        startedSince = []
        first = outcome
      }

      for info in fresh {
        if let old = held[info.session],
          HarnessSessionSummary.statusDiffers(old.summary, info.summary)
        {
          statusSeen[info.session] = now()
        }
      }
      let listed = Set(fresh.map(\.session))
      statusSeen = statusSeen.filter { listed.contains($0.key) }
      if sessions != fresh { sessions = fresh }
      listedSinceOpen = true
      onChange?()
      return HarnessListOutcome(listed: true, first: first)
    }

    /// A session this front end started or joined (`HarnessClient.startSession`,
    /// `attachSession`, or a `scratch-made`): listed with this client its watcher, unless
    /// it is already, so a front end can use it before its `session-started` comes.
    public func adopt(_ start: HarnessSessionStart) {
      if unconfirmed != nil { startedSince.insert(start.session) }
      gone.remove(start.session)
      if let index = sessions.firstIndex(where: { $0.session == start.session }) {
        if sessions[index].pid == nil, let pid = start.pid { sessions[index].pid = pid }
        return
      }
      sessions.append(
        HarnessSessionInfo(
          session: start.session, kind: start.kind, location: start.location,
          watchers: 1, pid: start.pid))
      onChange?()
    }

    // MARK: Starts in flight

    /// A start (or an attach) is out: until it ends, the traffic of a session no one
    /// watches yet is held.
    public func beginStart() { startsInFlight += 1 }

    /// A start's reply is in. The last one in flight drops what was held.
    public func endStart() {
      startsInFlight = max(0, startsInFlight - 1)
      if startsInFlight == 0 { heldTraffic = [:] }
    }

    /// Holds `message`, a session's traffic that no one watches, if a start is in flight
    /// (it may be that session's). Returns whether it was held.
    @discardableResult
    public func hold(_ message: HarnessMessage, for session: HarnessSessionID) -> Bool {
      guard startsInFlight > 0 else { return false }
      heldTraffic[session, default: []].append(message)
      return true
    }

    /// What was held for `session`, oldest first; the session's watch takes it.
    public func takeHeld(for session: HarnessSessionID) -> [HarnessMessage] {
      heldTraffic.removeValue(forKey: session) ?? []
    }

    /// Lets go of what was held for `session`.
    public func discardHeld(for session: HarnessSessionID) {
      heldTraffic[session] = nil
    }

    // MARK: Resetting

    /// A new harness: everything is forgotten, and a `list` still out is dropped.
    public func reset() {
      generation += 1
      sessions = []
      statusSeen = [:]
      kinds = []
      version = nil
      root = nil
      handovers = [:]
      listedSinceOpen = false
      ending = []
      gone = []
      listsInFlight = 0
      changed = ListChanges()
      unconfirmed = nil
      startedSince = []
      startsInFlight = 0
      heldTraffic = [:]
      onChange?()
    }
  }
#endif
