#if canImport(Observation)
  import Foundation
  import Observation

  /// What a front end holds of one editor session: the text, its revision and the
  /// file's, what the editor can do now, this watcher's role, and a waiting merge. It
  /// takes the session's frames (`take`) and sends its own through `send`; the view
  /// draws from it, hands it the writer's typing (`edit`), and applies the changes it
  /// is told of (`onChanges`, `onReplaced`) in place, so the cursor and scroll stay.
  /// The Mac's, and the phone's when it gets an editor, so it knows no session and no
  /// window.
  ///
  /// **The writer applies its edits at once** and sends each step against the revision
  /// it expects, keeping the steps until the process sends them back (`editor-changes`,
  /// origin `writer`). A step refused, or a change from elsewhere while its own wait,
  /// means its text is no longer the process's: it drops them and asks for the text
  /// again (`editor-refresh`), as the spec says.
  @MainActor
  @Observable
  public final class EditorDocument {
    /// What the editor can do now, as the last `editor-state` said; nil until the first.
    public private(set) var state: EditorState?
    /// The state's detail: a sentence, the rule, the size and the cap.
    public private(set) var detail = ViewerDetail()
    /// This watcher's role, as the harness last said; nil until it has.
    public private(set) var role: EditorRole?
    /// The process's revision of the text, as last confirmed.
    public private(set) var rev = 0
    /// The revision the file on disk holds.
    public private(set) var savedRev = 0
    /// Whether a text is held (the process has one: `rev` above 0, its content come).
    public private(set) var hasText = false
    /// The file, relative to the microspace root, and what it is, from the content.
    public private(set) var path = ""
    public private(set) var mediaType = "text/plain"
    public private(set) var sha256 = ""
    public private(set) var modified = ""
    /// A merge waiting for the writer: the disk's text and the differences.
    public private(set) var merge: EditorMerge?
    /// Why the session failed or ended, from the harness's side.
    public private(set) var failure: String?
    /// One more each time the whole text is replaced (a content): the view's undo
    /// history starts afresh.
    public private(set) var generation = 0
    /// The writer's steps not yet confirmed, with their changes (to send again on
    /// `resume()`), in order.
    private var steps: [(base: Int, changes: [EditorChange])] = []
    /// The writer's steps not yet confirmed: their base revisions, in order.
    public var unconfirmed: [Int] { steps.map { $0.base } }
    /// Waiting for a refresh's content, the text being out of step.
    public private(set) var resyncing = false
    /// The writer's typing was dropped while steps were unconfirmed (refused as stale, the
    /// role lost, the text out of step) and the process's text that replaced it differs
    /// from the local text, which had those steps in it; or the process's text is gone. So
    /// the front end can say "your last edit wasn't kept". A step the process had applied
    /// before a connection dropped, then refused on resend, raises nothing: the content
    /// that follows equals the local text. Set when the content arrives; stays set until
    /// `acknowledgeLostEdits()`.
    public private(set) var lostEdits = false

    /// The text as this front end has it: the process's, plus the writer's unconfirmed
    /// steps. Not observed (it changes on every keystroke); `generation` and the hooks
    /// say when.
    @ObservationIgnored public private(set) var storage = NSMutableString()
    public var text: String { storage as String }

    /// Sends one frame up. Set by the session's owner; nil before it starts.
    @ObservationIgnored public var send: ((EditorInput) -> Void)?
    /// Told each step applied from elsewhere (the disk, another window's writer), after
    /// it's in `storage`, so the view applies the same changes in place.
    @ObservationIgnored public var onChanges: (([EditorChange]) -> Void)?
    /// Told the whole text when it's replaced (a content), after it's in `storage`.
    @ObservationIgnored public var onReplaced: ((String) -> Void)?
    /// Told the file's conversation's step (`origin` `conversation`, fx-microprotocol
    /// 1.94.0), after it's in `storage`, in place of `onChanges`: the writer's view records
    /// it as one undo group, Undo Conversation Edit. Nil: it goes to `onChanges`.
    @ObservationIgnored public var onConversationChanges: (([EditorChange]) -> Void)?
    /// Told the selection the file's conversation sets (`editor-selection`, origin
    /// `conversation`), in the text's offsets now: the view selects and shows it.
    @ObservationIgnored public var onConversationSelection: ((EditorSpan) -> Void)?
    /// Told when the file moved and the editor with it (`editor-retargeted`): `path` is
    /// the new one; the text, revision and undo are kept.
    @ObservationIgnored public var onRetargeted: ((String) -> Void)?

    /// The selection last sent up (`select`), so an unchanged one isn't sent again.
    @ObservationIgnored private var sentSelection: (rev: Int, span: EditorSpan)?
    /// Steps were dropped (resync) and the content that settles whether they were lost
    /// hasn't come.
    @ObservationIgnored private var droppedSteps = false

    @ObservationIgnored private let prefix: String
    @ObservationIgnored private var counter = 0
    @ObservationIgnored private var assembly = EditorAssembly()

    /// `prefix` starts this front end's tags; it should differ between front ends.
    public init(prefix: String = "e" + UUID().uuidString.prefix(8).lowercased()) {
      self.prefix = prefix
    }

    // MARK: What the view asks

    /// This watcher writes.
    public var isWriter: Bool { role == .writer }

    /// Whether the writer may type now: it writes, the state takes edits, a text is
    /// held and in step, and no merge waits.
    public var canEdit: Bool {
      isWriter && (state?.editable ?? false) && hasText && merge == nil && !resyncing
    }

    /// The revision the writer's next step is against: the confirmed one plus its
    /// unconfirmed steps.
    public var expectedRev: Int { rev + unconfirmed.count }

    /// Edits wait to be saved: the row's quiet mark.
    public var isUnsaved: Bool { expectedRev > savedRev || state == .saveFailed }

    /// The file's name.
    public var name: String { (path as NSString).lastPathComponent }

    // MARK: Frames down

    public func take(_ event: EditorEvent) {
      switch event {
      case .state(let state, let detail, let rev, let savedRev, _):
        self.state = state
        self.detail = detail
        self.savedRev = savedRev
        failure = nil
        if state != .merging { merge = nil }
        if rev == 0 {
          // The process holds no text (refused, not text, too large, missing at opening).
          if droppedSteps || !steps.isEmpty { lostEdits = true }
          dropUnconfirmed()
          droppedSteps = false
          resyncing = false
          self.rev = 0
          if hasText || storage.length > 0 { replace(with: "") }
          hasText = false
        }
      case .content(let chunk):
        guard let whole = assembly.take(chunk) else { return }
        if let length = whole.length, (whole.data as NSString).length != length {
          // A broken reassembly: ask again rather than show it.
          refresh()
          return
        }
        rev = whole.rev
        // The local text has the unconfirmed steps in it (and any dropped ones, until it
        // is replaced): the content is a loss only if it differs.
        if droppedSteps || !steps.isEmpty, whole.data != (storage as String) {
          lostEdits = true
        }
        steps = []
        droppedSteps = false
        resyncing = false
        hasText = true
        path = whole.path
        mediaType = whole.mediaType
        sha256 = whole.sha256
        modified = whole.modified
        replace(with: whole.data)
      case .changes(let newRev, let base, let changes, let origin):
        if origin == .writer, isWriter, steps.first?.base == base {
          // Its own step, back as the confirmation: already in the text.
          steps.removeFirst()
          rev = newRev
          return
        }
        guard !resyncing else { return }
        guard unconfirmed.isEmpty, base == rev, hasText else {
          // Its own steps were against a text this step has changed: they'll be
          // refused (stale), and the refusal resyncs. Out of step otherwise.
          if unconfirmed.isEmpty { resync() } else { resyncing = true }
          return
        }
        guard EditorChange.apply(changes, to: storage) else {
          resync()
          return
        }
        rev = newRev
        if origin == .conversation, let onConversationChanges {
          onConversationChanges(changes)
        } else {
          onChanges?(changes)
        }
      case .saved(let savedRev, let sha256, let modified, _):
        self.savedRev = savedRev
        self.sha256 = sha256
        self.modified = modified
      case .merge(let chunk):
        guard let whole = assembly.take(chunk) else { return }
        merge = whole
      case .editRefused:
        // A step resent on `resume()` brings one refusal each; the first has asked.
        if !resyncing || !steps.isEmpty { resync() }
      case .role(let role):
        let lostWriting = isWriter && role != .writer
        self.role = role
        // Its unconfirmed steps may never be confirmed or refused now (another watcher
        // writes): take the process's text, and the steps with it, rather than wait.
        if lostWriting, !unconfirmed.isEmpty { resync() }
      case .selection(let selectionRev, let span, let origin, _):
        // Only the conversation's is shown: the writer's own is where it put it, and a
        // reader's view follows no one's cursor. One for an older text is out of date.
        guard origin == .conversation, selectionRev == rev, unconfirmed.isEmpty, hasText,
          span.to <= storage.length
        else { return }
        onConversationSelection?(span)
      case .retargeted(_, let newPath, _, _):
        path = newPath
        sentSelection = nil
        onRetargeted?(newPath)
      case .diagnostic, .refreshed, .unknown: break
      }
    }

    // MARK: Frames up

    /// The writer's typing: `changes`, in order, already applied to the view's text.
    /// Applied to `storage` too and sent; false (nothing sent) when it may not type now
    /// or the changes don't fit the text, and the view should take the text back.
    @discardableResult
    public func edit(_ changes: [EditorChange]) -> Bool {
      guard canEdit, !changes.isEmpty else { return false }
      guard EditorChange.apply(changes, to: storage) else {
        resync()
        return false
      }
      let base = expectedRev
      steps.append((base, changes))
      send?(.edit(baseRev: base, changes: changes, tag: nextTag()))
      return true
    }

    /// Asks for the state and the text again: a watcher that joined late, or a writer
    /// out of step.
    public func refresh() {
      send?(.refresh(tag: nextTag()))
    }

    /// The connection to the session came back (an `attached` for the session this
    /// holds): the writer sends its unconfirmed steps again, in order, each against its own
    /// base revision. A step the process refuses (stale) takes the usual path: the text is
    /// asked for again, and `lostEdits` is set. One that the process had already applied
    /// before the connection dropped is refused the same way, and its text comes back in
    /// the content. While the text is out of step the refresh is sent again instead, and a
    /// reader or a document with nothing waiting sends nothing.
    public func resume() {
      if resyncing {
        refresh()
        return
      }
      guard isWriter else { return }
      for step in steps {
        send?(.edit(baseRev: step.base, changes: step.changes, tag: nextTag()))
      }
    }

    /// The writer's selection (`from` = `to`: the cursor), for the process to keep: the
    /// file's conversation reads it (fx-microprotocol 1.94.0). Sent only by the writer,
    /// with a text in step, and only when it changed. False when nothing was sent.
    @discardableResult
    public func select(_ span: EditorSpan) -> Bool {
      guard isWriter, hasText, !resyncing, span.to <= storage.length else { return false }
      let rev = expectedRev
      if let sent = sentSelection, sent.rev == rev, sent.span == span { return false }
      sentSelection = (rev, span)
      send?(.select(rev: rev, selection: span, tag: nextTag()))
      return true
    }

    /// Save now (⌘S, Save Again).
    public func save() {
      send?(.save(tag: nextTag()))
    }

    /// A reader asks to write (Take Over).
    public func takeOver() {
      send?(.takeOver(tag: nextTag()))
    }

    /// Ends the waiting merge with the text `choices` make (by difference; yours where
    /// absent). False when no merge waits or this watcher doesn't write.
    @discardableResult
    public func resolve(_ choices: [Int: EditorMerge.Choice]) -> Bool {
      guard isWriter, let merge else { return false }
      let merged = merge.merged(yours: text, choices: choices)
      for frame in EditorInput.resolve(sha256: merge.sha256, text: merged, tag: nextTag()) {
        send?(frame)
      }
      return true
    }

    /// Keep All Mine or Take All from Disk.
    @discardableResult
    public func resolveAll(_ choice: EditorMerge.Choice) -> Bool {
      guard let merge else { return false }
      return resolve(Dictionary(uniqueKeysWithValues: merge.differences.indices.map { ($0, choice) }))
    }

    /// The session failed, or is over: said in the editor's place.
    public func fail(_ text: String) {
      failure = text
    }

    /// The front end has told the human about `lostEdits`.
    public func acknowledgeLostEdits() {
      lostEdits = false
    }

    // MARK: Private

    /// Forgets the unconfirmed steps; the text they made goes with them when the process's
    /// replaces it, and `lostEdits` is settled then, by whether it differs.
    private func dropUnconfirmed() {
      if !steps.isEmpty { droppedSteps = true }
      steps = []
    }

    private func resync() {
      dropUnconfirmed()
      resyncing = true
      refresh()
    }

    private func replace(with text: String) {
      storage = NSMutableString(string: text)
      generation += 1
      onReplaced?(text)
    }

    private func nextTag() -> String {
      counter += 1
      return "\(prefix)-\(counter)"
    }
  }
#endif
