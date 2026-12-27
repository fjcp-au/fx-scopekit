import Foundation
import MacsSharedCore

// The typed calls for the rest of the requests (code split D, piece 6b): the folder, the
// microspace, the scratch, the share and the session requests. Each sends one request
// through `HarnessClient.request` and maps its reply to the value the request is for;
// the harness's refusal (an `error`, or a `scratch-refused`), a failed or gone transport,
// and a reply of the wrong kind are all a `HarnessCallFailure`, so an app reads no
// `HarnessMessage` itself. There is no
// other way to send a request and read its reply.

/// A session the harness started, or joined (`start`, `attach`, `scratch-new`).
public struct HarnessSessionStart: Equatable, Sendable {
  public let session: HarnessSessionID
  public let kind: String
  public let location: String
  /// The session's process id, when the harness said (`started` only).
  public let pid: Int32?
  /// True when the harness joined a session already running (`attached`: a mover already
  /// up, a viewer already open) rather than starting one.
  public let attached: Bool

  public init(
    session: HarnessSessionID, kind: String, location: String, pid: Int32? = nil,
    attached: Bool = false
  ) {
    self.session = session
    self.kind = kind
    self.location = location
    self.pid = pid
    self.attached = attached
  }
}

/// What a `rescan` found (`rescanned`): the unarchived agents, and how many rows carry a
/// notice (lost, copy, name clash).
public struct HarnessRescan: Equatable, Sendable {
  public var agents: Int
  public var notices: Int

  public init(agents: Int, notices: Int) {
    self.agents = agents
    self.notices = notices
  }
}

/// How a scratch request went (`scratch-new`); a refusal is a failure, not a case.
public enum HarnessScratchOutcome: Equatable, Sendable {
  /// A scratch microspace made at `location` (absolute), folder `name`, its agent session
  /// started with this client its first watcher.
  case made(location: String, name: String, session: HarnessSessionID)
}

/// A scratch note the harness made (`scratch-note-new`): the file, the scratch microspace it
/// is in, and the editor session opened on it, this client its first watcher.
public struct HarnessScratchNote: Equatable, Sendable {
  /// The note's file (absolute).
  public var path: String
  /// The scratch microspace holding it (absolute).
  public var location: String
  /// The editor session on it (the wire's `id`).
  public var session: HarnessSessionID

  public init(path: String, location: String, session: HarnessSessionID) {
    self.path = path
    self.location = location
    self.session = session
  }
}

extension HarnessClient {
  /// Sends `request`, and maps its reply with `map`: nil from it is the wrong kind of
  /// reply. `what` names the request in the failure for that.
  private func call<T: Sendable>(
    _ request: HarnessRequest, _ what: String, _ map: (HarnessMessage) -> T?
  ) async -> Result<T, HarnessCallFailure> {
    let reply = await self.request(request)
    if let value = map(reply) { return .success(value) }
    switch reply {
    case .error(_, _, let message, let reason):
      return .failure(HarnessCallFailure(message: message, reason: reason))
    case .attachRefused(_, let message, let reason, let fileAgent):
      return .failure(HarnessCallFailure(message: message, reason: reason, agent: fileAgent))
    case .scratchRefused(_, _, let message):
      return .failure(
        HarnessCallFailure(message: message.isEmpty ? "\(what) was refused" : message))
    default: return .failure(HarnessCallFailure(message: "unexpected answer to \(what)"))
    }
  }

  // MARK: Folders and microspaces

  /// Lists the folder at `path` (absolute) in an anonymous harness (`add-folder`);
  /// returns its location.
  public func addFolder(path: String) async -> Result<String, HarnessCallFailure> {
    await call(.addFolder(path: path), "add-folder") {
      if case .folderAdded(_, let location) = $0 { location } else { nil }
    }
  }

  /// Lists the folders inside `location` (relative to the macrospace root; nil is the
  /// root) for a person picking where to make a microspace (`list-folders`), each with
  /// whether `make-microspace` would take it. `microspaces()` is the other list.
  public func folders(in location: String? = nil) async -> Result<[HarnessFolder], HarnessCallFailure>
  {
    await call(.listFolders(location: location), "list-folders") {
      if case .folders(_, _, let folders) = $0 { folders } else { nil }
    }
  }

  /// Unlists the folder at `location` (`remove-folder`), refused while a session runs
  /// there; returns the location.
  public func removeFolder(location: String) async -> Result<String, HarnessCallFailure> {
    await call(.removeFolder(location: location), "remove-folder") {
      if case .folderRemoved(_, let location) = $0 { location } else { nil }
    }
  }

  /// Makes the folder at `location` a microspace (`make-microspace`), at `address` when
  /// given; returns the address it has.
  public func makeMicrospace(
    location: String, address: String? = nil
  ) async -> Result<String, HarnessCallFailure> {
    await call(.makeMicrospace(location: location, address: address), "make-microspace") {
      if case .microspaceMade(_, _, let address) = $0 { address } else { nil }
    }
  }

  /// Links the orphaned file conversation to the file at `path` in the microspace at
  /// `location` (`relink`); `replace` lets it take the place of one the file has already.
  public func relink(
    conversation: String, location: String, path: String, replace: Bool = false
  ) async -> Result<Void, HarnessCallFailure> {
    await call(
      .relink(conversation: conversation, location: location, path: path, replace: replace),
      "relink"
    ) {
      if case .relinked = $0 { () } else { nil }
    }
  }

  /// Has the harness look again for what an orphaned file conversation, or a folder
  /// conversation whose `cwd` is gone, was paired with, and pair it (`repair`; fx-macroharness
  /// 1.110.0). Success is the new path (a file's, or the folder's) from the `relinked` answer.
  /// A refusal is a failure whose `reason` says why: `not-found`, `not-an-orphan`,
  /// `held-elsewhere`, `no-match`, `proposed`, `several-matches` or `search-limit` (a code
  /// this build doesn't know is kept as it came).
  public func repair(
    conversation: String, location: String
  ) async -> Result<String, HarnessCallFailure> {
    await call(.repair(conversation: conversation, location: location), "repair") {
      if case .relinked(_, _, _, let path) = $0 { path } else { nil }
    }
  }

  /// Has the harness scan the microspace at `location` for agent packages again
  /// (`rescan`; fx-microprotocol 6.11.0); its refreshed sessions follow, as at an open. Sent
  /// only when `hello` lists `agent-packages` (`canRescan`): without it the call fails at
  /// once, and nothing is sent.
  public func rescan(location: String) async -> Result<HarnessRescan, HarnessCallFailure> {
    guard canRescan else {
      return .failure(HarnessCallFailure(message: "the hub does not offer rescan"))
    }
    return await call(.rescan(location: location), "rescan") {
      if case .rescanned(_, _, let agents, let notices) = $0 {
        HarnessRescan(agents: agents, notices: notices)
      } else { nil }
    }
  }

  // MARK: Attach and detach

  /// Whether `attach-agent` and `detach-agent` are offered: the hub's `hello` named
  /// `attach-agent` (fx-microprotocol 8.7.0). An app shows Attach and Detach only on this.
  public var canAttach: Bool { offers(feature: HarnessFeature.attachAgent) }

  /// Attaches the agent `agent` (its stamp) of the microspace at `location` to the file at
  /// `path`, relative to the microspace's root (`attach-agent`; design 084222): its package
  /// moves beside the file. Success is the package's new path when the harness says it. A
  /// refusal is a failure whose `reason` says why: `file-has-agent` (with `agent`, the file's
  /// agent), `agent-busy`, `outside-microspace`, `not-a-file`, `held-elsewhere` or
  /// `not-found` (a code this build doesn't know is kept as it came). Sent only when `hello`
  /// lists `attach-agent` (`canAttach`): without it the call fails at once.
  public func attachAgent(
    agent: String, location: String, path: String
  ) async -> Result<String?, HarnessCallFailure> {
    guard canAttach else {
      return .failure(HarnessCallFailure(message: "the hub does not offer attach-agent"))
    }
    return await call(.attachAgent(agent: agent, location: location, path: path), "attach-agent") {
      (reply: HarnessMessage) -> String?? in
      guard case .agentAttached(_, _, _, let package) = reply else { return nil }
      return .some(package)
    }
  }

  /// Detaches the agent `agent` of the microspace at `location` from its file (`detach-agent`;
  /// design 084222). Success is the package's new path (`docs/Untitled.agent`) when the
  /// harness says it; a refusal (`not-attached`, `agent-busy`, ...) is a failure, and the
  /// call is gated, as for `attachAgent`.
  public func detachAgent(
    agent: String, location: String
  ) async -> Result<String?, HarnessCallFailure> {
    guard canAttach else {
      return .failure(HarnessCallFailure(message: "the hub does not offer detach-agent"))
    }
    return await call(.detachAgent(agent: agent, location: location), "detach-agent") {
      (reply: HarnessMessage) -> String?? in
      guard case .agentDetached(_, _, let package) = reply else { return nil }
      return .some(package)
    }
  }

  // MARK: New agent from a copy

  /// Whether `new-agent-from-copy` is offered: the hub's `hello` named it (fx-microprotocol
  /// 8.7.0). Without it a copy made in the Finder still shows as `copy`.
  public var canNewAgentFromCopy: Bool { offers(feature: HarnessFeature.newAgentFromCopy) }

  /// Makes a new agent of the package at `path` (from the microspace's root) of the microspace at
  /// `location`, copied by hand or by a drag (`new-agent-from-copy`). Success is the new agent's
  /// stamp when the harness says it. A refusal is a failure whose `reason` is `held-elsewhere` or
  /// `not-found` (a code this build doesn't know is kept as it came). Sent only when `hello`
  /// lists `new-agent-from-copy` (`canNewAgentFromCopy`): without it the call fails at once.
  public func newAgentFromCopy(
    location: String, path: String
  ) async -> Result<String?, HarnessCallFailure> {
    guard canNewAgentFromCopy else {
      return .failure(HarnessCallFailure(message: "the hub does not offer new-agent-from-copy"))
    }
    return await call(.newAgentFromCopy(location: location, path: path), "new-agent-from-copy") {
      (reply: HarnessMessage) -> String?? in
      guard case .newAgentMade(_, _, _, let conversation) = reply else { return nil }
      return .some(conversation)
    }
  }

  // MARK: Place

  /// Whether the harness takes a device's place (`place`, `place-source`): `hello` lists
  /// `place` (fx-microprotocol 6.14.0). Without it the place calls fail at once.
  public var canPlace: Bool { offers(feature: HarnessFeature.place) }

  /// A remote client reports its device's place, or withdraws it with nil (`place`). `device` is
  /// the device's `identifierForVendor`, `deviceName` its model, never the user's own name
  /// for it. Fails when the hub doesn't offer it, or refuses: the `reason` is
  /// `not-the-source` (the user chose another device), `no-source` (none is chosen) or
  /// `local-client` (a local client has no place to report).
  public func place(
    device: String, deviceName: String, place: Place?
  ) async -> Result<Void, HarnessCallFailure> {
    guard canPlace else {
      return .failure(HarnessCallFailure(message: "the hub does not offer place"))
    }
    return await call(.place(device: device, deviceName: deviceName, place: place), "place") {
      if case .placeSet = $0 { () } else { nil }
    }
  }

  /// The local client chooses the remote device whose place is the agents' (nil: none),
  /// returning the device now chosen. Fails when the hub doesn't offer `place`.
  public func placeSource(device: String?) async -> Result<String?, HarnessCallFailure> {
    guard canPlace else {
      return .failure(HarnessCallFailure(message: "the hub does not offer place"))
    }
    return await call(.placeSource(device: device), "place-source") {
      if case .placeSourceSet(_, let chosen) = $0 { .some(chosen) } else { nil }
    }
  }

  // MARK: Red Alert (item 093438)

  /// Whether the hub's `hello` lists `red-alert` (see `HarnessFeature.redAlert`).
  public var canRedAlert: Bool { offers(feature: HarnessFeature.redAlert) }

  /// Asks the hub to `declare` (with a `topic`), end (`off`), report (`status`) or let all
  /// agents go (`letAllGo`) a Red Alert; returns the hub's `detail`. Fails when the hub doesn't
  /// offer `red-alert`, or refuses.
  public func redAlert(
    _ action: RedAlertAction, topic: String? = nil
  ) async -> Result<String, HarnessCallFailure> {
    guard canRedAlert else {
      return .failure(HarnessCallFailure(message: "the hub does not offer red-alert"))
    }
    let result = await call(.redAlert(action: action, topic: topic), "red-alert") {
      if case .redAlertAnswer(_, let ok, let detail) = $0 { (ok, detail) } else { nil }
    }
    switch result {
    case .failure(let failure): return .failure(failure)
    case .success(let (ok, detail)):
      return ok ? .success(detail) : .failure(HarnessCallFailure(message: detail))
    }
  }

  // MARK: Output ticks (item 131522)

  /// Whether the hub's `hello` lists `output-ticks` (see `HarnessFeature.outputTicks`).
  public var canWatchOutputTicks: Bool { offers(feature: HarnessFeature.outputTicks) }

  /// Asks for the `output-ticks` line (`watch-output-ticks`). The ask lasts as long as the
  /// client's id, so ask again after each new `hello`. Fails when the hub doesn't offer it.
  public func watchOutputTicks() async -> Result<Void, HarnessCallFailure> {
    guard canWatchOutputTicks else {
      return .failure(HarnessCallFailure(message: "the hub does not offer output ticks"))
    }
    return await call(.watchOutputTicks, "watch-output-ticks") {
      if case .watchingOutputTicks = $0 { () } else { nil }
    }
  }

  // MARK: Declared processes (064538)

  /// Whether the hub's `hello` lists `process-control`: only then does a row show Stop or Start,
  /// since an older hub doesn't know the requests. A remote client is refused with an `error`.
  public var canControlProcesses: Bool { offers(feature: HarnessFeature.processControl) }

  /// Stops the declared process `name` of `microspace` (the row's own keys). Not answered: the
  /// `processes` broadcast follows. Check `canControlProcesses` first.
  public func stopProcess(microspace: String, name: String) {
    send(.processStop(microspace: microspace, name: name))
  }

  /// Starts a declared process that was stopped. Same keys and answer as `stopProcess`.
  public func startProcess(microspace: String, name: String) {
    send(.processStart(microspace: microspace, name: name))
  }

  // MARK: Reminders (mitp 8.11.0)

  /// Whether the hub's `hello` lists `reminders` (see `HarnessFeature.reminders`): only then
  /// does a reminder row show Cancel, since an older hub doesn't know `reminder-cancel`.
  public var canCancelReminders: Bool { offers(feature: HarnessFeature.reminders) }

  /// Cancels the reminder `id` of the agent with start stamp `stamp`, in the microspace
  /// `microspace` (`reminder-cancel`). Not answered: the new `scheduled-prompts` listing follows.
  /// Check `canCancelReminders` first.
  public func cancelReminder(microspace: String, stamp: String, id: String) {
    send(.reminderCancel(microspace: microspace, stamp: stamp, id: id))
  }

  /// Whether the hub's `hello` lists `reminder-switch` (`HarnessFeature.reminderSwitch`): only
  /// then does a reminder row offer Turn Off and Turn On Reminder.
  public var canSwitchReminders: Bool { offers(feature: HarnessFeature.reminderSwitch) }

  /// Switches the reminder `id` of the agent with start stamp `stamp` on or off
  /// (`reminder-enable`). Not answered: the new `scheduled-prompts` listing follows. Check
  /// `canSwitchReminders` first.
  public func switchReminder(microspace: String, stamp: String, id: String, on: Bool) {
    send(.reminderEnable(microspace: microspace, stamp: stamp, id: id, enabled: on))
  }

  // MARK: Compact before a cold event (mitp 8.35.0, 133819)

  /// Whether the hub's `hello` lists `prepare-cold` (`HarnessFeature.prepareCold`): only then
  /// does a quit or restart ask the agents to compact first.
  public var canPrepareCold: Bool { offers(feature: HarnessFeature.prepareCold) }

  /// Asks the hub to have its agents compact while their caches are warm (`prepare-cold`). The
  /// answer is not a reply to this call: `HarnessMessage.prepareColdProgress` events follow while
  /// any agent is going, then one `prepareColdAnswer`; it comes at once when nothing needs
  /// compacting. Check `canPrepareCold` first.
  public func prepareCold() {
    send(.prepareCold)
  }

  // MARK: MCP sign-ins (mitp 8.11.0)

  /// Whether the hub's `hello` lists `mcp-token` (see `HarnessFeature.mcpToken`).
  public var canSignInMcp: Bool { offers(feature: HarnessFeature.mcpToken) }

  /// Sends the token for the MCP server `key`, or nil with a `state` when there is none
  /// (`mcp-token`). Not answered. Only the stdio client may send it (macs's own connection; a remote or iOS client is refused), and `canSignInMcp` shows the hub knows the line, not that this is the stdio client.
  public func sendMcpToken(key: String, authorization: McpAuthorization?, state: McpTokenState) {
    send(.mcpToken(key: key, authorization: authorization, state: state))
  }

  // MARK: Stopping an agent (7.1.0)

  /// Whether the hub's `hello` lists `agent-stop` (see `HarnessFeature.agentStop`).
  public var canStopAgents: Bool { offers(feature: HarnessFeature.agentStop) }

  /// Stops the agent `agent` (a `CODE/NAME` address) after its turn (`stop-after-turn`). Not
  /// answered: the summary's `stop` follows.
  public func stopAfterTurn(agent: String) {
    send(.stopAfterTurn(agent: agent))
  }

  /// Lifts the stop on `agent` (`carry-on`). Not answered: the summary's `stop` goes.
  public func carryOn(agent: String) {
    send(.carryOn(agent: agent))
  }


  // MARK: Pacing

  /// Sets the pace (`pacing-set`, fx-microprotocol 6.16.0, `docs/pacing.md`): a policy, an
  /// override for a while, or back from it; the apps' Pace menu. Not answered: the new state
  /// follows as a `pacing` message, and an older harness, which has no pacer, ignores it (it may
  /// answer an unknown type with a stray `error`, which is harmless). No feature check: `hello`
  /// lists none for it, so a client with no `pacing` message yet shows no menu.
  public func setPacing(_ change: PacingChange) {
    send(.pacingSet(change))
  }

  /// Switch the agents `scope` names to the emergency provider (`on`), or back (`off`)
  /// (fx-microprotocol's `docs/emergency-provider.md`). Never answered: the new state follows as
  /// the summary's `emergency`. From a client every name must be a `CODE/NAME` address, and a
  /// scope that isn't (`EmergencyScope.isValidFromClient`: an invalid one, or a bare name, which
  /// the harness would refuse without an answer) is not sent; false then, true when sent.
  @discardableResult
  public func setEmergency(_ on: Bool, scope: EmergencyScope) -> Bool {
    guard scope.isValidFromClient else { return false }
    send(on ? .emergencyOn(scope) : .emergencyOff(scope))
    return true
  }

  // MARK: Scratch microspaces

  /// Sends a scratch request (`scratch-new`) and maps the outcome; any other request is a
  /// failure and is not sent. For an app that builds the request elsewhere; `scratchNew`
  /// builds it.
  public func scratch(
    _ request: HarnessRequest
  ) async -> Result<HarnessScratchOutcome, HarnessCallFailure> {
    switch request {
    case .scratchNew: break
    default: return .failure(HarnessCallFailure(message: "not a scratch request"))
    }
    return await call(request, "the scratch request") {
      switch $0 {
      case .scratchMade(_, let location, let name, let session):
        .made(location: location, name: name, session: session)
      default: nil
      }
    }
  }

  /// Makes a scratch microspace and starts its agent (`scratch-new`).
  public func scratchNew(
    name: String? = nil
  ) async -> Result<HarnessScratchOutcome, HarnessCallFailure> {
    await scratch(.scratchNew(name: name))
  }

  /// Makes an empty markdown note in the shared scratch microspace and opens an editor
  /// session on it (`scratch-note-new`). A refusal (the disk full, the folder unwritable) is
  /// a failure with the harness's words.
  public func scratchNoteNew() async -> Result<HarnessScratchNote, HarnessCallFailure> {
    await call(.scratchNoteNew, "the scratch note request") {
      guard case .scratchNoteMade(_, let path, let location, let session) = $0 else { return nil }
      return HarnessScratchNote(path: path, location: location, session: session)
    }
  }

  // MARK: Sharing

  /// Turns the harness's listener on (`share`), at `port` or any free one, for the phone
  /// that presents `token`; returns the port bound. `placeSource` (when the hub offers
  /// `place`, `canPlace`) names the remote device whose place is the agents'.
  public func share(
    port: Int? = nil, token: String, placeSource: String? = nil
  ) async -> Result<Int, HarnessCallFailure> {
    await call(.share(port: port, token: token, placeSource: placeSource), "share") {
      if case .shared(_, let port) = $0 { port } else { nil }
    }
  }

  /// Turns the listener off (`unshare`), dropping every remote client.
  public func unshare() async -> Result<Void, HarnessCallFailure> {
    await call(.unshare, "unshare") {
      if case .unshared = $0 { () } else { nil }
    }
  }

  // MARK: Sessions

  /// Starts a session of `kind` at `location` (`start`); `payload` is the kind's own
  /// start text. A viewer already open on the file, say, is joined (`attached` is true).
  public func startSession(
    kind: String, location: String, payload: String? = nil, liftStop: Bool = false
  ) async -> Result<HarnessSessionStart, HarnessCallFailure> {
    await sessionStart(
      .start(kind: kind, location: location, payload: payload, liftStop: liftStop), "start")
  }

  /// Becomes a watcher of the running `session` (`attach`).
  public func attachSession(
    _ session: HarnessSessionID
  ) async -> Result<HarnessSessionStart, HarnessCallFailure> {
    await sessionStart(.attach(session: session), "attach")
  }

  private func sessionStart(
    _ request: HarnessRequest, _ what: String
  ) async -> Result<HarnessSessionStart, HarnessCallFailure> {
    await call(request, what) {
      switch $0 {
      case .started(_, let session, let kind, let location, let pid):
        HarnessSessionStart(session: session, kind: kind, location: location, pid: pid)
      case .attached(_, let session, let kind, let location):
        HarnessSessionStart(session: session, kind: kind, location: location, attached: true)
      default: nil
      }
    }
  }

  /// Stops watching `session` (`detach`); the last watcher leaving ends it.
  public func detach(session: HarnessSessionID) async -> Result<Void, HarnessCallFailure> {
    await call(.detach(session: session), "detach") {
      if case .detached = $0 { () } else { nil }
    }
  }

  /// Ends `session` for every watcher (`stop`).
  public func stop(session: HarnessSessionID) async -> Result<Void, HarnessCallFailure> {
    await call(.stop(session: session), "stop") {
      if case .stopped = $0 { () } else { nil }
    }
  }

  /// Queues `text` on the agent session (`queue`); returns the entry's id. `editorContext`
  /// (the `editor_context` object, as JSON text) and `shell` (the shell a `$` line names)
  /// ride along as a `line` carries them. `append` (6.22.0) adds `text` to the last
  /// appendable queued entry, and the id returned is that entry's; see `HarnessRequest.queue`.
  public func queue(
    session: HarnessSessionID, text: String, editorContext: String? = nil, shell: String? = nil,
    append: Bool = false
  ) async -> Result<String, HarnessCallFailure> {
    await call(
      .queue(
        session: session, text: text, editorContext: editorContext, shell: shell, append: append),
      "queue"
    ) {
      if case .queued(_, _, let id) = $0 { id } else { nil }
    }
  }

  /// Takes the queued entry `id` back, unsent (`unqueue`).
  public func unqueue(
    session: HarnessSessionID, id: String
  ) async -> Result<Void, HarnessCallFailure> {
    await call(.unqueue(session: session, id: id), "unqueue") {
      if case .unqueued = $0 { () } else { nil }
    }
  }

  /// Sets the terminal session's paused label (`label`); returns the label as it is now.
  public func label(
    session: HarnessSessionID, paused: Bool
  ) async -> Result<Bool, HarnessCallFailure> {
    await call(.label(session: session, paused: paused), "label") {
      if case .labelled(_, _, let paused) = $0 { paused } else { nil }
    }
  }

  /// Pauses the agent session idle at its prompt (`pause`); its summary's `pausing` says
  /// when it ends.
  public func pause(session: HarnessSessionID) async -> Result<Void, HarnessCallFailure> {
    await call(.pause(session: session), "pause") {
      if case .pausing = $0 { () } else { nil }
    }
  }

  // MARK: Unpausing an agent and dismissing an ask (6.32.0)

  /// Whether `unpause` is offered: the hub's `hello` named it. Enable the control on this and
  /// on the session summary's `canUnpause` (the agent's MICA offers it too, and it is paused);
  /// an older hub says no.
  public var canUnpause: Bool { offers(feature: HarnessFeature.unpause) }

  /// Whether `dismiss` is offered: the hub's `hello` named it.
  public var canDismiss: Bool { offers(feature: HarnessFeature.dismiss) }

  /// Brings the paused agent session back to idle at its prompt (`unpause`): no turn starts,
  /// nothing is filed or resent. Fails, with nothing sent, when the hub doesn't offer it
  /// (`canUnpause`); the hub's own refusal (not paused, not at the prompt, restarting, a MICA
  /// too old) is a failure too, its message for the human.
  public func unpause(
    session: HarnessSessionID, liftStop: Bool = false
  ) async -> Result<Void, HarnessCallFailure> {
    guard canUnpause else {
      return .failure(HarnessCallFailure(message: "the hub does not offer unpause"))
    }
    return await call(.unpause(session: session, liftStop: liftStop), "unpause") {
      if case .unpaused = $0 { () } else { nil }
    }
  }

  /// Marks the session's open ask `ask` seen (`dismiss`), for every client: the summary's
  /// `dismissed` then names it. Fails, with nothing sent, when the hub doesn't offer it
  /// (`canDismiss`); a refusal (an ask that isn't the open one) is a failure; a second
  /// dismissal of the same ask succeeds.
  public func dismiss(
    session: HarnessSessionID, ask: String
  ) async -> Result<Void, HarnessCallFailure> {
    guard canDismiss else {
      return .failure(HarnessCallFailure(message: "the hub does not offer dismiss"))
    }
    return await call(.dismiss(session: session, ask: ask), "dismiss") {
      if case .dismissed = $0 { () } else { nil }
    }
  }

  // MARK: Restarting and stopping an agent, mid-turn too (hub 1.103.0)

  /// Whether a `restart-agent` for a session of `kind` is offered: the hub's `hello` named
  /// the feature (`restart-agent` for a viewer or an editor, `restart-folder-agent` for an
  /// agent session). The button is shown, and enabled, on this; an older hub says no.
  public func canRestartAgent(ofKind kind: String) -> Bool {
    HarnessFeature.restart(ofKind: kind).map { offers(feature: $0) } ?? false
  }

  /// Whether a `stop-agent` for a session of `kind` is offered (`stop-agent` for a viewer
  /// or an editor, `stop-folder-agent` for an agent session).
  public func canStopAgent(ofKind kind: String) -> Bool {
    HarnessFeature.stop(ofKind: kind).map { offers(feature: $0) } ?? false
  }

  /// Whether `rename-conversation` is offered: the hub's `hello` named it. An app enables
  /// its Rename… only on this; an older hub says no (the request would be refused as
  /// unknown).
  public var canRenameAgents: Bool { offers(feature: HarnessFeature.renameConversation) }

  /// Whether `archive-conversation` is offered: the hub's `hello` named it. An app shows its
  /// Archive only on this.
  public var canArchiveAgents: Bool { offers(feature: HarnessFeature.archiveConversation) }

  /// Whether the harness scans for agent packages and answers `rescan`.
  public var canRescan: Bool { offers(feature: HarnessFeature.agentPackages) }

  /// Restarts the agent of the session (`restart-agent`), mid-turn too: the answer comes at
  /// once, `was` saying whether MICA ran, and the session's summary carries `agentEnding`
  /// `restarting` until it is done. `kind` is the session's (`HarnessKind`). Fails, with
  /// nothing sent, when the hub doesn't offer it (`canRestartAgent(ofKind:)`); the hub's
  /// own refusal (a file with no conversation, a session of another kind) is a failure too.
  /// An agent session is replaced: its watchers see `session-ending` with `replaced_by`.
  public func restartAgent(
    session: HarnessSessionID, kind: String, liftStop: Bool = false
  ) async -> Result<HarnessAgentWas, HarnessCallFailure> {
    guard canRestartAgent(ofKind: kind) else {
      return .failure(HarnessCallFailure(message: "the hub does not offer restart-agent"))
    }
    return await call(.restartAgent(session: session, liftStop: liftStop), "restart-agent") {
      if case .agentRestarting(_, _, let was) = $0 { was } else { nil }
    }
  }

  /// Stops the agent of the session (`stop-agent`), mid-turn too: a file's agent sleeps
  /// again, an agent session ends. The answer comes at once, `was` saying whether MICA ran;
  /// the summary carries `agentEnding` `stopped` until it is done. Fails, with nothing
  /// sent, when the hub doesn't offer it (`canStopAgent(ofKind:)`).
  public func stopAgent(
    session: HarnessSessionID, kind: String
  ) async -> Result<HarnessAgentWas, HarnessCallFailure> {
    guard canStopAgent(ofKind: kind) else {
      return .failure(HarnessCallFailure(message: "the hub does not offer stop-agent"))
    }
    return await call(.stopAgent(session: session), "stop-agent") {
      if case .agentStopping(_, _, let was) = $0 { was } else { nil }
    }
  }
}

/// What a phone names in `push-register`'s `features` (6.32.0): what it can show of a push, so
/// the harness sends it nothing it cannot. A client sends them on every registration.
public enum HarnessPushFeature {
  /// The phone handles the quiet end alert (`fx.ended`, on the ask's collapse id) that
  /// replaces the background end push: never presented in the foreground, tidied at the
  /// next open.
  public static let endedAlert = "ended-alert"
}

/// The `hello.features` the client acts on (hub 1.103.0).
public enum HarnessFeature {
  /// `restart-agent` for a file (viewer or editor) session's agent.
  public static let restartAgent = "restart-agent"
  /// `resume-go-all` (mitp 8.32.0, 104536): `resume-go` with `all` starts every held entry.
  public static let resumeGoAll = "resume-go-all"
  /// `attach-agent` and `detach-agent` (fx-microprotocol 8.7.0).
  public static let attachAgent = "attach-agent"
  /// `new-agent-from-copy` (fx-microprotocol 8.7.0).
  public static let newAgentFromCopy = "new-agent-from-copy"
  /// `stop-agent` for a file session's agent.
  public static let stopAgent = "stop-agent"
  /// `restart-agent` for an agent session's agent.
  public static let restartFolderAgent = "restart-folder-agent"
  /// `stop-agent` for an agent session's agent.
  public static let stopFolderAgent = "stop-folder-agent"
  /// `rename-conversation`: the hub renames a conversation, running or stopped.
  public static let renameConversation = "rename-conversation"
  /// `archive-conversation`: the hub archives an inactive agent into its `z_archive/`.
  public static let archiveConversation = "archive-conversation"
  /// `unpause` (6.32.0): the hub brings a paused agent back to its prompt.
  public static let unpause = "unpause"
  /// `dismiss` (6.32.0): the hub marks a session's open ask seen.
  public static let dismiss = "dismiss"
  /// `agent-packages` (6.11.0): the hub scans for agent packages, answers `rescan`, and sends
  /// the summary's `package`, `lost`, `copy` and `clash`.
  public static let agentPackages = "agent-packages"
  /// `place` (6.14.0): a remote client reports its place, and the hub tells the agents.
  public static let place = Place.feature
  /// `agent-stop` (fx-microprotocol 7.1.0): stop after the turn, and carry on. mitp names it a
  /// feature of the `harness` line for MICA. `docs/agent-stop.md` and maha's docs say nothing
  /// of the hub's `hello` listing it for clients (checked 29 Nov 2026), so it is unsettled:
  /// gate the menu items on `canStopAgents` only once maha confirms it does.
  public static let agentStop = "agent-stop"
  /// `red-alert` (item 093438): the hub takes the `red-alert` request and answers
  /// `red-alert-answer`; its broadcast carries `by`, `builds` and `held`.
  public static let redAlert = "red-alert"
  /// `output-ticks` (item 131522): the hub sends a once-a-second line naming the sessions that
  /// wrote output, to a client that asked with `watch-output-ticks`.
  public static let outputTicks = "output-ticks"
  /// `nav-tree`: the hub sends `nav-root` and `nav-microspace` (see `NavTreeMessage`).
  public static let navTree = "nav-tree"
  /// `nav-levels`: the hub sends `nav-level` for each row a client opened (`nav-open`),
  /// takes `nav-close` and `nav-hidden`, and sends the `terminal` kind.
  public static let navLevels = "nav-levels"
  /// `processes`: the hub runs the microspaces' declared processes and sends `processes`.
  public static let processes = "processes"
  /// `process-control` (064538): the hub takes `process-stop` and `process-start` from a local
  /// client, and a declared process can read `stopped`.
  public static let processControl = "process-control"
  /// `reminders` (mitp 8.11.0): reminders live in the agent's package, the listing says
  /// `queued`, and the hub takes `reminder-cancel`.
  public static let reminders = "reminders"
  /// `reminder-calls` (arch's 100857 design): a reminder may hold a tool call, and the listing
  /// carries `call`, `timeout`, `last_exit` and `running`.
  public static let reminderCalls = "reminder-calls"
  /// `reminder-switch` (mitp 8.35.0, 140744): the listing carries `enabled`, and the hub takes
  /// `reminder-enable`.
  public static let reminderSwitch = "reminder-switch"
  /// `prepare-cold` (mitp 8.35.0, 133819): the hub takes `prepare-cold` from a client, and sends
  /// `prepare-cold-progress` and `prepare-cold-answer`.
  public static let prepareCold = "prepare-cold"
  /// `mcp-token` (mitp 8.11.0): the hub takes `mcp-token` and sends the MCP sign-in lines
  /// (`mcp-token-wanted`, `mcp-login-asked`, `mcp-logout-asked`) to the stdio client.
  public static let mcpToken = "mcp-token"

  /// The feature that offers a restart for a session of `kind`; nil for a kind with no agent.
  public static func restart(ofKind kind: String) -> String? {
    switch kind {
    case HarnessKind.viewer, HarnessKind.editor: restartAgent
    case HarnessKind.agent: restartFolderAgent
    default: nil
    }
  }

  /// The feature that offers a stop for a session of `kind`; nil for a kind with no agent.
  public static func stop(ofKind kind: String) -> String? {
    switch kind {
    case HarnessKind.viewer, HarnessKind.editor: stopAgent
    case HarnessKind.agent: stopFolderAgent
    default: nil
    }
  }
}
