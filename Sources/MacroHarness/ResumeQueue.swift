#if canImport(Observation)
  import Foundation
  import Observation

  /// The resume queue a front end shows from a `resume` session (`HarnessResumeEvent`): the
  /// latest snapshot, the strip's words and buttons, and the five requests a front end
  /// makes. The words are `ResumeSnapshot`'s (ResumeWords.swift).
  ///
  /// The queue holds what the harness last said and nothing it guessed: a request sends the
  /// input, and the change arrives as the next snapshot (to every watcher, this one
  /// included), so a refused request leaves nothing wrong on screen.
  @MainActor
  @Observable
  public final class ResumeQueue {
    /// The queue as the latest snapshot held it.
    public private(set) var snapshot = ResumeSnapshot.empty
    /// Whether a snapshot has arrived yet: a screen can tell "nothing to resume" from "not
    /// heard yet".
    public private(set) var hasSnapshot = false
    /// What the latest snapshot that changed anything is worth telling the user: the entries
    /// newly held, skipped or failed, and the queue newly held. Replaced by each snapshot
    /// that changes the queue, so read it after `receive` returns true. A front end that
    /// attaches late sees what is already held in its first.
    public private(set) var notices: [ResumeNotice] = []

    /// Where an input's payload goes: the resume session. Nil until `connect`; while nil a
    /// request sends nothing and every button is off.
    @ObservationIgnored private var send: (@MainActor (String) -> Void)?

    /// Whether the harness offers `resume-go-all` (`HarnessFeature.resumeGoAll`); an older one
    /// would do a bare go for "Start all", so the button stays off without it.
    @ObservationIgnored private var offersGoAll = false

    public init() {}

    /// Sends requests through `send`, which takes an `input`'s payload. `goAll`: the harness
    /// offers `resume-go-all`.
    public func connect(goAll: Bool = false, send: @escaping @MainActor (String) -> Void) {
      offersGoAll = goAll
      self.send = send
    }

    /// Sends requests to the resume session `session` of `client`. `refused` gets the
    /// harness's message if it refuses one.
    public func connect(
      client: HarnessClient, session: HarnessSessionID, refused: HarnessClient.Refusal? = nil
    ) {
      offersGoAll = client.offers(feature: HarnessFeature.resumeGoAll)
      send = { payload in
        _ = client.sendInput(session: session, payload: payload, refused: refused)
      }
    }

    /// Stops sending (the session ended). What the queue holds stays, until `reset()`.
    public func disconnect() {
      send = nil
    }

    /// Takes a resume session's `event` payload; any other payload, and a type this client
    /// doesn't know, is not its business. Returns whether the queue changed.
    @discardableResult
    public func receive(payload: String) -> Bool {
      guard let next = ResumeSnapshot(payload: payload) else { return false }
      guard !hasSnapshot || next != snapshot else { return false }
      notices = next.notices(since: hasSnapshot ? snapshot : nil)
      snapshot = next
      hasSnapshot = true
      return true
    }

    /// Forgets everything: a new client, or a session that ended. The next snapshot (sent on
    /// attach) fills it again.
    public func reset() {
      snapshot = .empty
      hasSnapshot = false
      notices = []
    }

    // MARK: What the strip shows

    /// Whether the strip is shown: any entry is listed.
    public var showsStrip: Bool { snapshot.showsStrip }

    /// "Resuming: 2 running, 3 queued, 1 held".
    public var stripText: String { snapshot.stripText }

    /// The queue's own state in words (paused, held and why); nil when simply running.
    public var note: String? { snapshot.queueNote() }

    /// The entries, in the order they run.
    public var entries: [ResumeEntry] { snapshot.entries }

    /// One entry's state in plain words.
    public func words(for entry: ResumeEntry) -> String { snapshot.words(for: entry) }

    // MARK: The buttons

    /// "Pause" is on: running, something waiting, and connected.
    public var canPause: Bool { send != nil && snapshot.controls.pause }

    /// "Resume now" is on: paused or held by `ask`, and connected.
    public var canResumeNow: Bool { send != nil && snapshot.controls.resumeNow }

    /// "Start all" is on: it would change something, connected, and the harness offers it.
    public var canStartAll: Bool { send != nil && offersGoAll && snapshot.controls.startAll }

    /// "Skip all" is on: something queued or held, and connected.
    public var canSkipAll: Bool { send != nil && snapshot.controls.skipAll }

    /// A row's buttons, off when not connected. Judged by the entry as the held snapshot has
    /// it, never by the value passed in (a row may hold one from an earlier snapshot); an
    /// entry no longer listed has every button off.
    public func controls(for entry: ResumeEntry) -> ResumeEntryControls {
      guard send != nil, let current = current(entry) else {
        return ResumeEntryControls(skip: false, startNow: false)
      }
      return snapshot.controls(for: current)
    }

    /// The held snapshot's entry with `entry`'s id, if it is still listed.
    private func current(_ entry: ResumeEntry) -> ResumeEntry? {
      snapshot.entries.first { $0.id == entry.id }
    }

    // MARK: The requests

    /// Pauses the queue: nothing new starts. Sends nothing unless "Pause" is on.
    public func pause() {
      guard canPause, let send else { return }
      send(HarnessResumeInput.pause.payload)
    }

    /// "Resume now": clears a pause and an `ask` hold, and nothing else. Sends nothing unless
    /// it is on.
    public func resumeNow() {
      guard canResumeNow, let send else { return }
      send(HarnessResumeInput.go().payload)
    }

    /// "Start this one": starts a held entry whatever it was held for, leaving the queue's
    /// state alone. Sends nothing unless the entry's button is on.
    public func start(_ entry: ResumeEntry) {
      guard controls(for: entry).startNow, let send, let current = current(entry) else { return }
      send(HarnessResumeInput.go(current.target).payload)
    }

    /// "Start all": starts every held entry the queue can (a pause and the `ask` hold clear
    /// too); the heat, the pacer and the cap still wait. Sends nothing unless it is on.
    public func startAll() {
      guard canStartAll, let send else { return }
      send(HarnessResumeInput.goAll.payload)
    }

    /// Skips one entry: not resumed, and listed until the queue is done. Sends nothing unless
    /// the entry's button is on.
    public func skip(_ entry: ResumeEntry) {
      guard controls(for: entry).skip, let send, let current = current(entry) else { return }
      send(HarnessResumeInput.skip(current.target).payload)
    }

    /// Skips every entry not yet started. Sends nothing unless "Skip all" is on.
    public func skipAll() {
      guard canSkipAll, let send else { return }
      send(HarnessResumeInput.skipAll.payload)
    }
  }
#endif
