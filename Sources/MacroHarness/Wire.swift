import Foundation
import MacsSharedCore

// The macro harness protocol, version 1 (fx-macroharness `docs/protocol.md`; the serde
// types are its `crates/macroharness-core/src/wire.rs`): one JSON object per line each
// way, tagged by a kebab-case `type`. Additive-first, as the spec asks of a client: an
// unknown type decodes to `.unknown` and is skipped, unknown fields are ignored, and a
// missing optional field is absent. A `hello` whose `protocol` this client doesn't know is
// refused (`HarnessClient`).

/// A session's id: harness-assigned, `s1`, `s2`, ..., never reused within one harness.
public typealias HarnessSessionID = String

/// What a `decide` does with an approval: `approve` sends MICA `y`, `deny` sends `n`, and
/// `readPass` (wire word `read-pass`; since 6.16.0) sends `r`, the Chrome read pass, which
/// only an approval that offered it (`read_pass_host` on the `approve`) accepts, and
/// `fiveMinutes` (wire word `five-minutes`; since 6.26.0) sends `5`: approve, and open MICA's
/// five-minute pass bound to the ask. A client shows its button only when the approve line
/// has no `read_pass_host` and the command is not `chrome-*`
/// (`ApprovalOffer.offersFiveMinutes(command:)`): the harness refuses it at a read-pass gate
/// and at a `chrome-*` gate, and the approval stays open ("opens no five-minute pass (a
/// Chrome or read-pass approval): answer it another way", a `HarnessDecideRefusal.other`
/// read in the harness's words). An older harness answers "unknown variant". A new case is
/// a source break for an exhaustive `switch` over a `HarnessDecision`.
public enum HarnessDecision: String, Equatable, Sendable {
  case approve
  case deny
  case readPass = "read-pass"
  case fiveMinutes = "five-minutes"
}

/// What an agent was doing when a `restart-agent` or `stop-agent` came (hub 1.103.0): `awake`
/// (MICA ran, so it is ended now) or `asleep` (none ran, so it is only a label change).
public enum HarnessAgentWas: String, Equatable, Sendable {
  case awake
  case asleep
}

/// One request, client to harness. Every request may carry `req`, which its reply
/// echoes; `HarnessClient` assigns them.
public enum HarnessRequest: Equatable, Sendable {
  /// Every session, of every kind: answered with `sessions`.
  case list
  /// A new session of `kind` at `location` (a folder within the macrospace, relative to
  /// its root); `payload` is the kind's own start options, as JSON text (nil: none). The
  /// requester is its first watcher. Answered with `started` (a `mover` already running
  /// is joined instead: `attached`).
  /// `liftStop` (item 101150, `lift_stop`): the human confirmed it, so an agent's stop mark is
  /// lifted; sent only when true, and an older maha ignores it.
  case start(kind: String, location: String, payload: String? = nil, liftStop: Bool = false)
  /// Become one of a session's watchers: answered with `attached`, then its catch-up.
  case attach(session: HarnessSessionID)
  /// Stop watching it; the last watcher leaving ends it. Answered with `detached`.
  case detach(session: HarnessSessionID)
  /// End it for every watcher. Answered with `stopped`.
  case stop(session: HarnessSessionID)
  /// The kind's own input, as JSON text (an agent session's: one MicroProtocol inbound
  /// line). No reply unless it is refused, with an `error`.
  case input(session: HarnessSessionID, payload: String)
  /// Liveness: answered with `pong`.
  case ping
  /// The local client only (fx-macroharness 0.6.0): listen for remote clients over HTTP
  /// on `port` (nil: one the system picks), each of which must carry `token`. Answered
  /// with `shared`, giving the port bound. While shared, the same port (or none)
  /// replaces the token; another port is refused.
  /// `placeSource` (the place feature, `HarnessFeature.place`) names the device whose place
  /// is the agents' (its `identifierForVendor`); nil leaves the choice as it was.
  case share(port: Int?, token: String, placeSource: String? = nil)
  /// The local client only: stop listening, dropping every remote client. Answered with
  /// `unshared`.
  case unshare
  /// Every microspace in the macrospace (fx-macroharness 0.7.0), walked afresh: answered
  /// with `microspaces`.
  case microspaces
  /// A line for the session's next prompt (fx-macroharness 0.9.0), for a client whose
  /// agent isn't at its prompt: the harness queues it (sent at once if the prompt is
  /// already open) and answers with `queued`, giving the entry's id.
  ///
  /// It carries what a `line` carries: the editor context (the `editor_context` object, as
  /// JSON text) and the shell a `$` line names. The harness hands both to MICA's `line` as
  /// they came. Nil for either leaves it out.
  ///
  /// `append` (6.22.0) asks the harness to add `text` to the session's last queued
  /// watcher entry that has no shell (`QueuedEntries.lastAppendable`), keeping its id,
  /// instead of making a new entry; none such makes a new one. Sent only when true, so a
  /// harness that doesn't know it queues a new entry as before.
  case queue(
    session: HarnessSessionID, text: String, editorContext: String? = nil, shell: String? = nil,
    append: Bool = false)
  /// Takes back a watcher's queued entry, unsent: answered with `unqueued`. An unknown id,
  /// or a mail entry, is refused with an `error`.
  case unqueue(session: HarnessSessionID, id: String)
  /// An anonymous harness's local client only (fx-macroharness 0.14.0, "Anonymous: no
  /// macrospace"): list the folder at `path` (absolute, an existing directory). Answered
  /// with `folder-added`, giving its location (its canonical path); every client then
  /// gets `microspaces-changed`. A folder already listed changes nothing.
  case addFolder(path: String)
  /// The same: unlist the folder at `location`. Answered with `folder-removed`, then the
  /// broadcast; refused while any session runs there.
  case removeFolder(location: String)
  /// A phone's APNs device token, as hex, and which APNs it is for (`sandbox` or
  /// `production`; fx-macroharness 1.2.0, "Phone notifications"): the harness pushes to
  /// it from now on. Answered with `push-registered`. `features` (6.32.0) are what this
  /// client can show beyond the base, e.g. `ended-alert` (`HarnessPushFeature`); left out
  /// of the line when empty, which is how an older client registers.
  case pushRegister(token: String, environment: String, features: [String] = [])
  /// The phone forgets this harness: no more pushes to `token`. Answered with
  /// `push-unregistered`.
  case pushUnregister(token: String)
  /// The session this client has on screen now (fx-macroharness 1.2.0); nil for none (the
  /// app in the background, the window not focused). Answered with `focused`; a session
  /// that isn't running is refused. The client's focus goes when it disconnects.
  case focus(session: HarnessSessionID?)
  /// Sets (`paused` true) or clears a terminal's paused label (fx-macroharness 1.5.0,
  /// "Pausing"), from any client, watching or not: a label only, nothing reaches the shell.
  /// Answered with `labelled`; refused for a session that isn't a terminal. The harness
  /// clears it itself when the shell works again (input, a command starting, its output).
  case label(session: HarnessSessionID, paused: Bool)
  /// Pauses an agent session idle at its prompt (fx-macroharness 1.5.0), as the user does at
  /// the keyboard: the harness's own blank Enters until MICA is away. Answered with
  /// `pausing` once the first has gone; refused (an `error` saying why) unless idle at
  /// its prompt with nothing queued and no pause going, and for a session not an agent.
  case pause(session: HarnessSessionID)
  /// Brings a paused agent session back to idle at its prompt (6.32.0, maha's `unpause`):
  /// it files nothing and starts no turn. Answered with `unpaused`; refused (an `error` saying
  /// why) unless the session is an agent, `paused`, at the `prompt` gate and not restarting,
  /// and for a MICA too old to unpause. Send it only when `hello`'s `features` name `unpause`
  /// (`HarnessFeature.unpause`), and enable the control on the summary's `canUnpause`. It also
  /// stops a `pausing` in flight.
  /// `liftStop` as on `start`.
  case unpause(session: HarnessSessionID, liftStop: Bool = false)
  /// The rows this client has open (`nav-open`, feature `nav-levels`): added to its open set,
  /// each answered with a `nav-level` (see `NavLevel`). Only rows shown open: a row under a
  /// closed one counts as closed.
  case navOpen(keys: [String])
  /// Rows this client closed (`nav-close`): taken off its open set; no answer.
  case navClose(keys: [String])
  /// Whether this client shows hidden files (`nav-hidden`); false until it says. A change
  /// re-sends each open level.
  case navHidden(show: Bool)
  /// Marks the session's open ask seen (6.32.0, maha's `dismiss`), from any client, attached or
  /// not: `ask` is the id the push carried (`fx.ask`, the one `decide` takes; Macromail's is
  /// `held`). Answered with `dismissed`; the summary's `dismissed` then names it, in every
  /// client's `session-updated`. The ask itself still waits. Refused (an `error`) for an ask
  /// that isn't the session's open one, or no such session; a second dismissal of the same ask
  /// is answered `dismissed` again. Send it only when `hello`'s `features` name `dismiss`
  /// (`HarnessFeature.dismiss`).
  case dismiss(session: HarnessSessionID, ask: String)
  /// Restarts the agent of a file (viewer or editor) session, or of a folder's agent session
  /// (hub 1.103.0), even mid-turn: the hub ends MICA and starts it again on the same
  /// conversation. Answered at once, to the requester alone, with `agentRestarting`;
  /// refused (an `error`) for a session of another kind, or a file with no conversation.
  /// Send it only when `hello`'s `features` name `restart-agent` (a file's) or
  /// `restart-folder-agent` (an agent session's).
  /// `liftStop` as on `start`.
  case restartAgent(session: HarnessSessionID, liftStop: Bool = false)
  /// Stops the agent likewise, mid-turn included (hub 1.103.0): answered with
  /// `agentStopping`; the file's agent sleeps again, an agent session's ends. Its
  /// features are `stop-agent` and `stop-folder-agent`.
  case stopAgent(session: HarnessSessionID)
  /// Approves or denies an agent's approval by its ask's id (fx-macroharness `decide`,
  /// "Answering from the notification"), from any client, attached or not: `ask` is the id
  /// the gate carried (`MicaTranscript.gateAsk`, a push's `fx.ask`). Answered with `decided`;
  /// refused (an `error` saying why) for a gate already answered, one the session has asked
  /// past, an ask it never had (a question has no decide) or a session not an agent.
  case decide(session: HarnessSessionID, ask: String, decision: HarnessDecision)
  /// Answers an approval that offers choices (fx-macroharness's `decide` with a `choice`):
  /// `choice` is an `ApprovalChoice.id` the gate offered (`HarnessPendingApproval.choices`, a push's
  /// `fx.choices`). Sent as a `decide` with the `choice` added; `decision` is `approve`, which
  /// the harness ignores when a `choice` is set. The reply is the same `decided`; an id the
  /// gate didn't offer is an `error` (`HarnessDecideRefusal.noSuchChoice`). Send it only for
  /// a gate that offered choices: an older harness ignores `choice` and takes `decision:
  /// approve`, so Compact first or Not now would go through as Send.
  case decideChoice(session: HarnessSessionID, ask: String, choice: String)
  /// Makes the folder at `location` (relative to the root, as a session's) a microspace
  /// with its microbox (fx-macroharness 1.6.0, "Making a microspace"), from any client.
  /// `address` is its mail address; nil for the default (the folder's name, lowercased,
  /// letters and digits only). Answered with `microspace-made`, then every client gets
  /// `microspaces-changed`; a refusal is an `error` whose message shows as it is.
  case makeMicrospace(location: String, address: String? = nil)
  /// Lists the subfolders of the folder at `location` (relative to the root; nil for the
  /// root), each marked whether `make-microspace` would take it (fx-macroharness 1.7.0,
  /// "Browsing for a folder"), for a client that can't browse the Mac's disk. Answered
  /// with `folders`; a location that can't be listed is refused with an `error`, as is
  /// the request in an anonymous harness.
  case listFolders(location: String? = nil)
  /// Links an orphaned file conversation (`conversation`, its id or stamp) to the file at
  /// `path` (relative to the root of the microspace at `location`), from any client
  /// (fx-macroharness 1.91.0, "File sessions"). A file with a conversation of its own is
  /// refused, unless `replace`, which orphans that one. Answered with `relinked`.
  case relink(conversation: String, location: String, path: String, replace: Bool = false)
  /// Looks again for the file an orphaned file conversation was paired with, or the folder a
  /// folder conversation's `cwd` named, and pairs it (`conversation` is its id or stamp, in
  /// the microspace at `location`; fx-macroharness 1.110.0, "Re-pairing a moved file or
  /// folder"). Answered with `relinked` (the new path, a file's or the folder's), or an
  /// `error` whose `reason` says why not.
  case repair(conversation: String, location: String)
  /// Has the harness scan the microspace at `location` for agent packages again, and send its
  /// refreshed sessions as at an open (fx-microprotocol 6.11.0, `docs/agent-packages.md`).
  /// Answered with `rescanned`. Send it only when `hello`'s `features` name `agent-packages`
  /// (`HarnessFeature.agentPackages`).
  case rescan(location: String)
  /// Attaches the agent `agent` (its id or stamp) of the microspace at `location` to the file at
  /// `path`, relative to that microspace's root (design 084222, "One kind of agent"): its
  /// package moves beside the file. Answered with `agentAttached`, or an `error` whose `reason` is
  /// `agent-busy`, `outside-microspace`, `not-a-file`, `held-elsewhere` or `not-found`
  /// (`attachRefused` for `file-has-agent`, which names the file's agent).
  case attachAgent(agent: String, location: String, path: String)
  /// Makes a new agent of the package at `path` (from the microspace `location`'s root) that was
  /// copied by hand or by a drag (`new-agent-from-copy`, fx-microprotocol 8.7.0): the harness
  /// gives it a new stamp, drops the copied core session and lock record, and rescans. Answered
  /// with `newAgentMade`, or an `error` whose `reason` is `held-elsewhere` or `not-found`.
  case newAgentFromCopy(location: String, path: String)
  /// Detaches the agent `agent` of the microspace at `location` from its file: it keeps its
  /// folder and is renamed `Untitled`, `Untitled 1`, ... Answered with `agentDetached`, or an `error`
  /// (`agent-busy`, `held-elsewhere`, `not-found` or `not-attached`).
  case detachAgent(agent: String, location: String)
  /// Makes a scratch microspace (named from `name` when given) and starts its agent, this
  /// client its first watcher (fx-macroharness 1.92.0; mitp `docs/scratch.md`). Answered
  /// with `scratch-made`, or `scratch-refused`.
  case scratchNew(name: String? = nil)
  /// Makes an empty markdown note in the shared scratch microspace's `notes/` folder and
  /// opens an editor session on it, this client its first watcher (mitp `docs/scratch.md`,
  /// "Scratch notes"). Answered with `scratch-note-made`, or `scratch-refused`.
  case scratchNoteNew
  /// Lists a folder of a microspace the harness serves (mitp `docs/browse.md`, mitp
  /// 1.102.0): `microspace` a location, absolute or relative to the macrospace; `path` within
  /// it (nil: its root). Answered with `dir-listing`, or `browse-refused`.
  case listDir(microspace: String, path: String? = nil, dotFiles: Bool = false)
  /// One page of a conversation's current segment, newest page first. `before` is the
  /// cursor a `history-page` gave; `limit` 0 means the harness's default. Answered with
  /// `history-page`, or `browse-refused`.
  case conversationHistory(
    conversation: String, microspace: String? = nil, before: String? = nil, limit: Int = 0)
  /// Deletes the conversation at `location` (a microspace) named by `conversation` — a
  /// directory name, a stamp, or a unique prefix of either (fx-macroharness 1.96.0,
  /// "Deleting a conversation"), from any client. A session running on it is stopped
  /// first; a conversation another harness holds is refused. Answered with
  /// `conversation-removed`; a refusal is an `error` whose message is for a human.
  case deleteConversation(conversation: String, location: String)
  /// Archives the inactive agent `conversation` (what `deleteConversation` takes) of the
  /// microspace at `location`: MICA moves it into a `z_archive/` folder beside it
  /// (fx-macroharness, "Archiving an agent"). Offered only when `hello`'s `features` name
  /// `archive-conversation` (`HarnessFeature.archiveConversation`). Answered with
  /// `conversation-archived`; a refusal is an `error` whose message is for a human.
  case archiveConversation(conversation: String, location: String)
  /// Lists the conversations of the microspace at `location`, or of every microspace when
  /// nil, newest first (fx-macroharness 0.11.0, "Listing conversations"). Answered with
  /// `conversations`; a location that isn't a microspace is refused with an `error`.
  case conversations(location: String? = nil)
  /// Makes `conversation` (its id or stamp) the mail recipient of the microspace at
  /// `location`, until another is nominated ("Mail prompting"). Answered with `nominated`;
  /// a refusal is an `error`.
  case nominate(conversation: String, location: String)
  /// Renames the conversation of the microspace at `location` (`conversation`: a stamp, which
  /// is stable, or a directory name) to `name`: MICA's own rename, which appends `-{slug of
  /// name}` to the stamp and keeps the typed name as the label. A running agent renames
  /// itself and a stopped one is renamed by a one-shot; either way the answer is
  /// `conversation-renamed`, and a refusal (a name another conversation has, a conversation
  /// another harness holds, an older MICA) is an `error` whose message is for a human. Send it
  /// only when `hello`'s `features` name `rename-conversation` (`HarnessFeature.renameConversation`).
  /// Anything a client stores per agent is keyed by the stamp, never the directory name,
  /// which this changes.
  case renameConversation(conversation: String, location: String, name: String)
  /// A remote client reports where its device is (the `place` feature, mitp 6.14.0, the
  /// design's maha wire): `device` is its `identifierForVendor`, `deviceName` its model
  /// (never the user's own name for it), `place` the place or nil to withdraw it. Answered
  /// with `place-set`, or an `error` whose `reason` is `not-the-source`, `no-source` or
  /// `local-client`; the harness fills in the place's `source`.
  case place(device: String, deviceName: String, place: Place?)
  /// The local client only: choose the remote device whose place is the agents', or nil for
  /// none. Answered with a `place-source` echo (the reply is not yet specified).
  case placeSource(device: String?)
  /// Set the pace (fx-microprotocol 6.16.0, `docs/pacing.md`): a policy, an override for a while,
  /// or back from it. Never answered: the new state follows as `pacing`.
  case pacingSet(PacingChange)
  /// Stop the agent after its turn (fx-microprotocol 7.1.0, `docs/agent-stop.md`), `agent` a
  /// `CODE/NAME` address. The client form has no `req` and no answer: the summary's `stop`
  /// follows. `carryOn` lifts a stop.
  case stopAfterTurn(agent: String)
  case carryOn(agent: String)
  /// A Red Alert request (item 093438): `topic` goes only with `declare`. Answered with
  /// `red-alert-answer`; send it only when `hello` names `red-alert` (`HarnessFeature.redAlert`).
  case redAlert(action: RedAlertAction, topic: String?)
  /// Switch the agents named to the emergency provider (fx-microprotocol's
  /// `docs/emergency-provider.md`), or back with `emergencyOff`. From a client every name in
  /// `.agents` must be a `CODE/NAME` address (a bare name is refused), and the scope must be
  /// valid (`EmergencyScope.isValid`). Never answered: the new state follows as `provider-changed`
  /// in the summary (`emergency`). An older harness ignores it, perhaps with a stray `error`.
  case emergencyOn(EmergencyScope)
  case emergencyOff(EmergencyScope)
  /// Ask for the once-a-second `output-ticks` line (the `output-ticks` feature, item 131522),
  /// answered with `watching-output-ticks`. The ask lasts as long as the client's id, a resumed
  /// stream included; a new `hello` means asking again.
  case watchOutputTicks
  /// Cancel a reminder (the `reminders` feature, `HarnessFeature.reminders`): the agent is named by
  /// its start stamp. Not answered; the new `scheduled-prompts` listing follows. A refusal is an `error`.
  case reminderCancel(microspace: String, stamp: String, id: String)
  /// Stop the declared process `name` of the microspace at `microspace` (the row's own keys), from
  /// a local client only (the `process-control` feature, `HarnessFeature.processControl`). Not
  /// answered; the `processes` broadcast follows, with the row `stopped`. A refusal is an `error`.
  case processStop(microspace: String, name: String)
  /// Start a declared process a client stopped (same feature and keys as `processStop`).
  case processStart(microspace: String, name: String)
  /// Switch a reminder on or off (the `reminder-switch` feature, `HarnessFeature.reminderSwitch`,
  /// 140744). Not answered; the new `scheduled-prompts` listing follows. A refusal is an `error`.
  case reminderEnable(microspace: String, stamp: String, id: String, enabled: Bool)
  /// Ask the harness to have every agent compact while its cache is warm, before a quit or
  /// restart that loads a new prompt or tools (the `prepare-cold` feature,
  /// `HarnessFeature.prepareCold`, 133819). No fields. The `prepare-cold-progress` events and
  /// the `prepare-cold-answer` follow; a refusal is an `error`.
  case prepareCold
  /// An MCP server's token, from the stdio client alone (the `mcp-token` feature,
  /// `HarnessFeature.mcpToken`): the answer to `mcp-token-wanted`, and again at every change.
  /// `authorization` is nil when there is none. Not answered; any other client is refused with
  /// an `error`. Never logged: `McpAuthorization` shows its size only.
  case mcpToken(key: String, authorization: McpAuthorization?, state: McpTokenState)

  /// The request as written on the wire, without its newline. A payload that isn't JSON
  /// goes as a JSON string, so the line is always valid and the harness says what's wrong.
  public func wireLine(req: String?) -> String {
    var object: [String: Any] = [:]
    switch self {
    case .list: object["type"] = "list"
    case .start(let kind, let location, let payload, let liftStop):
      object = ["type": "start", "kind": kind, "location": location]
      if let payload { object["payload"] = Self.json(payload) }
      if liftStop { object["lift_stop"] = true }
    case .attach(let session): object = ["type": "attach", "session": session]
    case .detach(let session): object = ["type": "detach", "session": session]
    case .stop(let session): object = ["type": "stop", "session": session]
    case .input(let session, let payload):
      object = ["type": "input", "session": session, "payload": Self.json(payload)]
    case .ping: object["type"] = "ping"
    case .share(let port, let token, let placeSource):
      object = ["type": "share", "token": token]
      if let port { object["port"] = port }
      if let placeSource { object["place_source"] = placeSource }
    case .unshare: object["type"] = "unshare"
    case .microspaces: object["type"] = "microspaces"
    case .queue(let session, let text, let editorContext, let shell, let append):
      object = ["type": "queue", "session": session, "text": text]
      if let editorContext { object["editor_context"] = Self.json(editorContext) }
      if let shell { object["shell"] = shell }
      if append { object["append"] = true }
    case .unqueue(let session, let id):
      object = ["type": "unqueue", "session": session, "id": id]
    case .addFolder(let path): object = ["type": "add-folder", "path": path]
    case .removeFolder(let location): object = ["type": "remove-folder", "location": location]
    case .pushRegister(let token, let environment, let features):
      object = ["type": "push-register", "token": token, "environment": environment]
      if !features.isEmpty { object["features"] = features }
    case .pushUnregister(let token): object = ["type": "push-unregister", "token": token]
    case .focus(let session):
      object["type"] = "focus"
      if let session { object["session"] = session }
    case .label(let session, let paused):
      object = ["type": "label", "session": session, "paused": paused]
    case .pause(let session): object = ["type": "pause", "session": session]
    case .unpause(let session, let liftStop):
      object = ["type": "unpause", "session": session]
      if liftStop { object["lift_stop"] = true }
    case .dismiss(let session, let ask):
      object = ["type": "dismiss", "session": session, "ask": ask]
    case .navOpen(let keys): object = ["type": "nav-open", "keys": keys]
    case .navClose(let keys): object = ["type": "nav-close", "keys": keys]
    case .navHidden(let show): object = ["type": "nav-hidden", "show": show]
    case .restartAgent(let session, let liftStop):
      object = ["type": "restart-agent", "session": session]
      if liftStop { object["lift_stop"] = true }
    case .stopAgent(let session): object = ["type": "stop-agent", "session": session]
    case .decide(let session, let ask, let decision):
      object = ["type": "decide", "session": session, "ask": ask, "decision": decision.rawValue]
    case .decideChoice(let session, let ask, let choice):
      object = [
        "type": "decide", "session": session, "ask": ask,
        "decision": HarnessDecision.approve.rawValue, "choice": choice,
      ]
    case .makeMicrospace(let location, let address):
      object = ["type": "make-microspace", "location": location]
      if let address { object["address"] = address }
    case .listFolders(let location):
      object["type"] = "list-folders"
      if let location { object["location"] = location }
    case .relink(let conversation, let location, let path, let replace):
      object = [
        "type": "relink", "conversation": conversation, "location": location, "path": path,
      ]
      if replace { object["replace"] = true }
    case .repair(let conversation, let location):
      object = ["type": "repair", "conversation": conversation, "location": location]
    case .rescan(let location):
      object = ["type": "rescan", "location": location]
    case .attachAgent(let agent, let location, let path):
      object = ["type": "attach-agent", "agent": agent, "location": location, "path": path]
    case .detachAgent(let agent, let location):
      object = ["type": "detach-agent", "agent": agent, "location": location]
    case .newAgentFromCopy(let location, let path):
      object = ["type": "new-agent-from-copy", "location": location, "path": path]
    case .scratchNew(let name):
      object["type"] = "scratch-new"
      if let name { object["name"] = name }
    case .scratchNoteNew:
      object["type"] = "scratch-note-new"
    case .listDir(let microspace, let path, let dotFiles):
      object = ["type": "list-dir", "microspace": microspace]
      if let path { object["path"] = path }
      if dotFiles { object["dot_files"] = true }
    case .conversationHistory(let conversation, let microspace, let before, let limit):
      object = ["type": "conversation-history", "conversation": conversation]
      if let microspace { object["microspace"] = microspace }
      if let before { object["before"] = before }
      if limit > 0 { object["limit"] = limit }
    case .deleteConversation(let conversation, let location):
      object = ["type": "delete-conversation", "conversation": conversation, "location": location]
    case .archiveConversation(let conversation, let location):
      object = ["type": "archive-conversation", "conversation": conversation, "location": location]
    case .conversations(let location):
      object["type"] = "conversations"
      if let location { object["location"] = location }
    case .nominate(let conversation, let location):
      object = ["type": "nominate", "conversation": conversation, "location": location]
    case .renameConversation(let conversation, let location, let name):
      object = [
        "type": "rename-conversation", "conversation": conversation, "location": location,
        "name": name,
      ]
    case .place(let device, let deviceName, let place):
      object = [
        "type": "place", "device": device, "device_name": deviceName,
        "place": place?.object ?? NSNull(),
      ]
    case .placeSource(let device):
      object = ["type": "place-source", "device": device ?? NSNull()]
    case .pacingSet(let change):
      object = change.object
      object["type"] = "pacing-set"
    case .stopAfterTurn(let agent):
      object = ["type": "stop-after-turn", "agent": agent]
    case .carryOn(let agent):
      object = ["type": "carry-on", "agent": agent]
    case .redAlert(let action, let topic):
      object = ["type": "red-alert", "action": action.rawValue]
      if let topic { object["topic"] = topic }
    case .emergencyOn(let scope):
      object = scope.object
      object["type"] = "emergency-on"
    case .emergencyOff(let scope):
      object = scope.object
      object["type"] = "emergency-off"
    case .watchOutputTicks:
      object = ["type": "watch-output-ticks"]
    case .processStop(let microspace, let name):
      object = ["type": "process-stop", "microspace": microspace, "name": name]
    case .processStart(let microspace, let name):
      object = ["type": "process-start", "microspace": microspace, "name": name]
    case .reminderCancel(let microspace, let stamp, let id):
      object = ["type": "reminder-cancel", "microspace": microspace, "stamp": stamp, "id": id]
    case .reminderEnable(let microspace, let stamp, let id, let enabled):
      object = [
        "type": "reminder-enable", "microspace": microspace, "stamp": stamp, "id": id,
        "enabled": enabled,
      ]
    case .prepareCold:
      object = ["type": "prepare-cold"]
    case .mcpToken(let key, let authorization, let state):
      object = [
        "type": "mcp-token", "key": key, "state": state.rawValue,
        "authorization": authorization.map { $0.value as Any } ?? NSNull(),
      ]
    }
    if let req { object["req"] = req }
    let data = try! JSONSerialization.data(
      withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    return String(decoding: data, as: UTF8.self)
  }

  /// The session the request is about, if any.
  public var session: HarnessSessionID? {
    switch self {
    case .attach(let session), .detach(let session), .stop(let session), .input(let session, _),
      .queue(let session, _, _, _, _), .unqueue(let session, _), .label(let session, _),
      .pause(let session), .unpause(let session, _), .dismiss(let session, _),
      .decide(let session, _, _), .decideChoice(let session, _, _), .restartAgent(let session, _),
      .stopAgent(let session):
      session
    case .focus(let session): session
    case .list, .start, .ping, .share, .unshare, .microspaces, .addFolder, .removeFolder,
      .pushRegister, .pushUnregister, .makeMicrospace, .listFolders, .relink, .repair,
      .navOpen, .navClose, .navHidden, .rescan, .attachAgent, .detachAgent, .newAgentFromCopy, .scratchNew, .scratchNoteNew, .listDir, .conversationHistory,
      .deleteConversation, .archiveConversation, .conversations, .nominate, .renameConversation, .place, .placeSource,
      .pacingSet, .stopAfterTurn, .carryOn, .redAlert, .emergencyOn, .emergencyOff, .watchOutputTicks,
      .reminderCancel, .reminderEnable, .prepareCold, .mcpToken, .processStop, .processStart:
      nil
    }
  }

  private static func json(_ text: String) -> Any {
    (try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]))
      ?? text
  }
}

/// One session, as `sessions` lists it.
public struct HarnessSessionInfo: Equatable, Sendable {
  public var session: HarnessSessionID
  public var kind: String
  public var location: String
  public var watchers: Int
  /// The instance's process id; nil for an instance that isn't a process.
  public var pid: Int32?
  /// What it is doing (fx-macroharness 0.7.0); nil for a kind that gives none.
  public var summary: HarnessSessionSummary?

  public init(
    session: HarnessSessionID, kind: String, location: String, watchers: Int, pid: Int32? = nil,
    summary: HarnessSessionSummary? = nil
  ) {
    self.session = session
    self.kind = kind
    self.location = location
    self.watchers = watchers
    self.pid = pid
    self.summary = summary
  }
}

/// Why a session ended (`session-ending`'s and `session-ended`'s `reason`).
public enum HarnessEndReason: Equatable, Sendable {
  /// A client sent `stop`.
  case stopped
  /// The instance exited by itself.
  case exited
  /// Its last watcher detached, or was dropped after the grace period.
  case lastWatcherLeft
  /// The harness is stopping.
  case shutdown
  /// A reason from a newer harness.
  case other(String)

  public init(wire: String) {
    self =
      switch wire {
      case "stopped": .stopped
      case "exited": .exited
      case "last-watcher-left": .lastWatcherLeft
      case "shutdown": .shutdown
      default: .other(wire)
      }
  }

  /// The session's MICA deleted its own conversation and exited (fx-macroharness 1.1.0's
  /// `conversation-deleted`, on both `session-ending` and `session-ended`): there is
  /// nothing left to restart. Carried as `.other`, so no switch over the reasons breaks.
  public static let conversationDeleted = HarnessEndReason.other("conversation-deleted")

  /// Whether this is `conversationDeleted`.
  public var isConversationDeleted: Bool { self == .conversationDeleted }

  /// MICA asked to be restarted and the harness relaunched it (fx-macroharness 1.97.0's
  /// `restarting`, on both `session-ending` and `session-ended`). Carried as `.other`, so
  /// no switch over the reasons breaks; `HarnessEndInfo` says which session replaced it.
  public static let restarting = HarnessEndReason.other("restarting")

  /// MICA asked to switch to another agent and the harness started it (the switch design's
  /// `switching`, on both `session-ending` and `session-ended`). Carried as `.other`, so no
  /// switch over the reasons breaks; `replacedBy` says which session replaced it.
  public static let switching = HarnessEndReason.other("switching")

  /// The idle rule ended the agent (`idle`, on both `session-ending` and `session-ended`): a
  /// clean stop, not a failure. Carried as `.other`, so no switch over the reasons breaks.
  public static let idle = HarnessEndReason.other("idle")

  /// Whether this is a `restarting` end, with or without a replacement named. A switch is not
  /// a restart: see `isSwitching`, and `isReplaced` for either.
  public var isRestarting: Bool {
    self == .restarting || (replacedBy != nil && wireWord == Self.restartingWire)
  }

  /// Whether this is a `switching` end, with or without a replacement named.
  public var isSwitching: Bool {
    self == .switching || (replacedBy != nil && wireWord == Self.switchingWire)
  }

  /// Whether a new session took this one's place: a `restarting` or `switching` end that
  /// named it. A client follows `replacedBy` when this is true.
  public var isReplaced: Bool { replacedBy != nil }

  /// A `restarting` end whose relaunch started: the decoded `session-ending` and
  /// `session-ended` carry the new session here (fx-macroharness 1.97.0's `replaced_by`),
  /// as `.other("restarting replaced_by=<id>")`, so no case or pattern changes shape. Test
  /// with `isRestarting`, not `== .restarting`, which is only the end with no replacement.
  public static func restarting(replacedBy session: HarnessSessionID) -> HarnessEndReason {
    .other("\(restartingWire) replaced_by=\(session)")
  }

  /// A `switching` end whose new session started: carried as
  /// `.other("switching replaced_by=<id>")`, as `restarting(replacedBy:)` is.
  public static func switching(replacedBy session: HarnessSessionID) -> HarnessEndReason {
    .other("\(switchingWire) replaced_by=\(session)")
  }

  /// The session that replaced this one, for a `restarting` or `switching` end that named it;
  /// else nil.
  public var replacedBy: HarnessSessionID? {
    guard case .other(let wire) = self else { return nil }
    for word in [Self.restartingWire, Self.switchingWire] {
      let prefix = "\(word) replaced_by="
      if wire.hasPrefix(prefix) {
        let id = String(wire.dropFirst(prefix.count))
        return id.isEmpty ? nil : id
      }
    }
    return nil
  }

  /// The reason's word without any `replaced_by`: `restarting`, `switching`, or the rest.
  private var wireWord: String? {
    guard case .other(let wire) = self else { return nil }
    return wire.split(separator: " ").first.map(String.init)
  }

  /// The end `reason` and `replaced_by` of a `session-ending` or `session-ended` line.
  init(wire: String, replacedBy: String?) {
    if let id = replacedBy, !id.isEmpty, wire == Self.restartingWire {
      self = .restarting(replacedBy: id)
    } else if let id = replacedBy, !id.isEmpty, wire == Self.switchingWire {
      self = .switching(replacedBy: id)
    } else {
      self.init(wire: wire)
    }
  }

  private static let restartingWire = "restarting"
  private static let switchingWire = "switching"
}

/// What a `session-ending` or `session-ended` says beyond the message's cases: the session
/// that replaced this one (fx-macroharness 1.97.0's `replaced_by`, on a `restarting` end
/// whose relaunch started; nil on every other end, and on a relaunch that failed, whose
/// watchers are not moved). Read from the line, so the cases keep their shape. After
/// `session-started` for the new session, the old one's watchers each get an unsolicited
/// `attached` (no `req`), then `session-ending`, then `session-ended`.
public struct HarnessEndInfo: Equatable, Sendable {
  public var replacedBy: HarnessSessionID?

  public init(replacedBy: HarnessSessionID? = nil) {
    self.replacedBy = replacedBy
  }

  /// The `session-ending` or `session-ended` on `line`; nil for any other line.
  public init?(line: String) {
    guard line.contains("\"session-end"), let data = line.data(using: .utf8),
      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let type = object["type"] as? String, type == "session-ending" || type == "session-ended"
    else { return nil }
    replacedBy = (object["replaced_by"] as? String).flatMap { $0.isEmpty ? nil : $0 }
  }
}

/// What a `hello` says beyond `HarnessMessage.hello`: the Mac it runs on and whether it is
/// the "(no macrospace)" window's harness. Read from the line, so the case keeps its shape.
public struct HarnessHelloInfo: Equatable, Sendable {
  /// The Mac a harness runs on (`hello`'s `host`): `id` is stable per Mac, the same over
  /// the LAN and Tailscale; `name` is its name, else the id.
  public struct Host: Equatable, Hashable, Sendable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
      self.id = id
      self.name = name
    }
  }

  /// nil when the harness names no Mac (or an empty id).
  public var host: Host?
  /// fx-macroharness 0.14.0's `"anonymous": true`: its folders are listed by absolute
  /// location, with no root, no mover and no mail. False when absent.
  public var anonymous: Bool
  /// What the hub offers beyond its protocol's base (hub 1.103.0's `features`): empty when
  /// absent, as for an older hub. A front end uses a feature only when it is named here;
  /// `HarnessClient.offers(_:)` asks.
  public var features: Set<String>
  /// The macrospace's window color (maha's `hello` `color`, as `[macroscope] color` gives
  /// it): the text as sent, trimmed; nil when absent or empty, as for an older harness.
  /// `windowColor` reads it.
  public var color: String?

  /// What `color` says: nil when absent, `none` or not a color (the window shows none).
  public var windowColor: WindowColor? {
    guard let color, let parsed = WindowColor.parse(color) else { return nil }
    return parsed
  }

  public init(
    host: Host? = nil, anonymous: Bool = false, features: Set<String> = [], color: String? = nil
  ) {
    self.host = host
    self.anonymous = anonymous
    self.features = features
    self.color = color
  }

  /// The `hello` on `line`; nil for any other line.
  public init?(line: String) {
    guard line.contains("\"hello\""), let data = line.data(using: .utf8),
      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      object["type"] as? String == "hello"
    else { return nil }
    if let host = object["host"] as? [String: Any], let id = host["id"] as? String, !id.isEmpty {
      let name = (host["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
      self.host = Host(id: id, name: name ?? id)
    }
    anonymous = object["anonymous"] as? Bool ?? false
    features = Set((object["features"] as? [Any] ?? []).compactMap { $0 as? String })
    color = (object["color"] as? String).map { $0.trimmingCharacters(in: .whitespaces) }
      .flatMap { $0.isEmpty ? nil : $0 }
  }
}

/// One line from the harness: a reply, a broadcast, or a session's own traffic.
public enum HarnessMessage: Equatable, Sendable {
  /// The first line to every client: the protocol version, the harness's build, the
  /// session kinds it can start, the macrospace root, absolute, and this client's own id
  /// (fx-macroharness 0.7.0), as a terminal's summary names its `controller`. A `hello`
  /// without one is from a harness too old to speak to: it doesn't decode. Its `host` and
  /// `anonymous` are `HarnessHelloInfo`'s (kept out of this case, so its shape holds).
  case hello(protocolVersion: Int, version: String, kinds: [String], root: String, client: Int)

  // Replies: exactly one per request (none for an accepted `input`), to the requester.
  case sessions(req: String?, sessions: [HarnessSessionInfo])
  /// `pid` is the instance's process id (nil when the harness has none to give).
  case started(
    req: String?, session: HarnessSessionID, kind: String, location: String, pid: Int32? = nil)
  case attached(req: String?, session: HarnessSessionID, kind: String, location: String)
  case detached(req: String?, session: HarnessSessionID)
  case stopped(req: String?, session: HarnessSessionID)
  case pong(req: String?)
  /// The listener is on, at `port` (fx-macroharness 0.6.0).
  case shared(req: String?, port: Int)
  /// The listener is off.
  case unshared(req: String?)
  /// Every microspace in the macrospace, in order of location (fx-macroharness 0.7.0).
  case microspaces(req: String?, items: [HarnessMicrospace])
  /// The line is queued as entry `id` (fx-macroharness 0.9.0).
  case queued(req: String?, session: HarnessSessionID, id: String)
  /// The entry `id` was taken back, unsent.
  case unqueued(req: String?, session: HarnessSessionID, id: String)
  /// An anonymous harness listed the folder, at `location` (fx-macroharness 0.14.0).
  case folderAdded(req: String?, location: String)
  /// An anonymous harness unlisted the folder at `location`.
  case folderRemoved(req: String?, location: String)
  /// The phone's token is registered (fx-macroharness 1.2.0).
  case pushRegistered(req: String?)
  /// The phone's token is forgotten.
  case pushUnregistered(req: String?)
  /// This client's focus is `session` now (nil: none; fx-macroharness 1.2.0).
  case focused(req: String?, session: HarnessSessionID?)
  /// The terminal's paused label is `paused` now (fx-macroharness 1.5.0).
  case labelled(req: String?, session: HarnessSessionID, paused: Bool)
  /// The agent session's pause has begun: its first blank Enter has gone
  /// (fx-macroharness 1.5.0). Its summary's `pausing` is true until MICA is away.
  case pausing(req: String?, session: HarnessSessionID)
  /// The agent is back at its prompt (6.32.0): its summary's `state` is no longer `paused`.
  case unpaused(req: String?, session: HarnessSessionID)
  /// The session's open ask `ask` is marked dismissed (6.32.0); its summary's `dismissed`
  /// carries the id.
  case dismissed(req: String?, session: HarnessSessionID, ask: String)
  /// The agent's restart has begun (hub 1.103.0): `was` says whether MICA ran. The session's
  /// summary carries `agent_ending` `restarting` until it is done.
  case agentRestarting(req: String?, session: HarnessSessionID, was: HarnessAgentWas)
  /// The agent's stop has begun (hub 1.103.0); `agent_ending` is `stopped` until done.
  case agentStopping(req: String?, session: HarnessSessionID, was: HarnessAgentWas)
  /// The approval `ask` was answered by a `decide`: `decision` was sent to MICA.
  case decided(req: String?, session: HarnessSessionID, ask: String, decision: HarnessDecision)
  /// The folder at `location` (normalised) is a microspace now, its microbox's address
  /// `address` (fx-macroharness 1.6.0); `microspaces-changed` follows, to every client.
  case microspaceMade(req: String?, location: String, address: String)
  /// The subfolders of the folder at `location` (normalised: `.` for the root), in walk
  /// order (fx-macroharness 1.7.0).
  case folders(req: String?, location: String, folders: [HarnessFolder])
  /// The orphaned conversation is the file's now (fx-macroharness 1.91.0): its `about`
  /// and the index are written, and a session open on the file, asleep, takes it.
  case relinked(req: String?, conversation: String, location: String, path: String)
  /// The microspace at `location` was scanned for agent packages (fx-microprotocol 6.11.0):
  /// `agents` are the unarchived agents found, `notices` how many rows carry a notice (lost,
  /// copy, name clash). The refreshed sessions follow, as at an open.
  case rescanned(req: String?, location: String, agents: Int, notices: Int)
  /// The agent is attached (design 084222; fx-microprotocol 8.7.0): `agent` is the one asked
  /// about, `path` its file and `package` its package's new path, each nil when the harness
  /// didn't say. It has an `agent` and no `session`, which tells it from `attached`, the
  /// answer to `attach`. The refreshed summary follows.
  case agentAttached(req: String?, agent: String?, path: String?, package: String?)
  /// The agent is detached (as `agentAttached`): `package` is its package's new path
  /// (`docs/Untitled.agent`), nil when the harness didn't say.
  case agentDetached(req: String?, agent: String?, package: String?)
  /// A refusal of `attach-agent` with `reason` `file-has-agent`: `fileAgent` is the stamp of
  /// the agent the file already has, so a client can offer to detach it (an `error` with a
  /// `file_agent`).
  case attachRefused(req: String?, message: String, reason: String?, fileAgent: String)
  /// The copied package at `path` is a new agent (`new-agent-from-copy`): `conversation` is its
  /// new stamp, nil when the harness didn't say. The refreshed listing follows.
  case newAgentMade(req: String?, location: String?, path: String?, conversation: String?)
  /// A scratch microspace made at `location` (absolute), folder `name`, its agent's
  /// `session` started (fx-macroharness 1.92.0); `microspaces-changed` came first.
  case scratchMade(req: String?, location: String, name: String, session: HarnessSessionID)
  /// A scratch note made at `path` (absolute) in the scratch microspace at `location`, its
  /// editor session `session` (the wire's `id`, as `started`'s) open with this client its
  /// first watcher.
  case scratchNoteMade(req: String?, path: String, location: String, session: HarnessSessionID)
  /// A scratch request refused; nothing changed, except under `failed`.
  case scratchRefused(req: String?, reason: ScratchRefusal, message: String)
  /// A folder's entries (mitp `docs/browse.md`): `path` is the one listed, relative to
  /// the microspace; folders and microspaces first, then files, each by name.
  case dirListing(req: String?, microspace: String, path: String, entries: [HarnessDirEntry])
  /// One page of a conversation's history. `entries` are replay `history` entries, oldest
  /// first, each as compact JSON text (MicroProtocol's `MicaRecordEntry` reads one);
  /// `before` is the cursor for the next older page, nil when `more` is false.
  case historyPage(
    req: String?, conversation: String, entries: [String], before: String?, more: Bool)
  /// A browse request refused.
  case browseRefused(req: String?, reason: BrowseRefusal, message: String)
  /// The conversation at `location` is gone (fx-macroharness 1.96.0); `conversation` is
  /// the directory name deleted, which a prefix in the request may have named only in
  /// part. To the requester alone: no broadcast tells the others, so a client lists the
  /// conversations again after this. When `mailRecipientCleared`, the microspace's mail
  /// recipient named the conversation and was cleared too, and `microspaces-changed`
  /// arrived first. `bin` is where MICA put it in the Bin (item 093940); nil when it was
  /// removed for good (off macOS, or a MICA before 3.67.0).
  case conversationRemoved(
    req: String?, location: String, conversation: String, mailRecipientCleared: Bool,
    bin: String? = nil)
  /// An agent was archived (answer to `archive-conversation`, to the requester alone):
  /// `conversation` is the id the request resolved to, `archived` where it went, from the
  /// microspace root (`z_archive/tabs.agent`). When `mailRecipientCleared`, the microspace's
  /// mail recipient named it and was cleared, and `microspaces-changed` arrived first. An
  /// archived agent is never listed: a client lists conversations again after this.
  case conversationArchived(
    req: String?, location: String, conversation: String, archived: String,
    mailRecipientCleared: Bool)
  /// The conversations of the microspace asked for (every microspace's when none was),
  /// newest first; an item without a `location` and an `id` is skipped.
  case conversations(req: String?, items: [HarnessConversation])
  /// `conversation` (its full id) is `location`'s mail recipient now.
  case nominated(req: String?, location: String, conversation: String)
  /// A conversation was renamed (answer to `rename-conversation`, to the requester alone):
  /// `conversation` is the old directory name, `renamed` the new one, empty while `pending`
  /// (a running agent whose MICA has yet to answer), and `stamp` the conversation's stamp,
  /// which does not change.
  case conversationRenamed(
    req: String?, location: String, conversation: String, renamed: String, stamp: String,
    pending: Bool)
  /// A request refused, or a line that was no request; `message` is for a human. `reason`
  /// is the optional kebab-case code the harness adds to a refusal a client may act on
  /// (e.g. `file-has-conversation`); nil when it sends none. A code this build doesn't
  /// know is kept as it came.
  case error(req: String?, session: HarnessSessionID?, message: String, reason: String? = nil)

  // The registry, to every client.
  /// With the session's first `summary` (nil until it has one).
  case sessionStarted(
    session: HarnessSessionID, kind: String, location: String, summary: HarnessSessionSummary?)
  /// A viewer's window should be shown (design 095948): the harness opened `session` for an
  /// `open-file-viewer` that asked for a window. To every client, live only, never replayed;
  /// it follows the viewer's `session-started` when the viewer is new. The phone skips it.
  case showWindow(session: HarnessSessionID)
  /// The session's summary changed (fx-macroharness 0.7.0): it replaces the last one
  /// whole. At most one a second per session.
  case sessionUpdated(session: HarnessSessionID, summary: HarnessSessionSummary)
  /// The session has ended and its instance is on its way out (fx-macroharness 0.3.0); not
  /// sent when the instance exited by itself. `session-ended` follows once it has gone,
  /// unless the harness couldn't kill it.
  case sessionEnding(session: HarnessSessionID, reason: HarnessEndReason)
  /// The session is fully gone: its instance has exited and its process group been killed
  /// (since fx-macroharness 0.3.0; before, it could come while the instance was still
  /// exiting). `code` is the instance's exit code (nil: killed by a signal).
  case sessionEnded(session: HarnessSessionID, reason: HarnessEndReason, code: Int32?)
  /// Mail waits for an agent the harness can't prompt (fx-macroharness 0.8.0, "Mail
  /// prompting"): `count` messages for `conversation` (a stamp; nil for mail bound for a
  /// new conversation) of the microspace at `microspace` (a location). Sent again when the
  /// count or the reason changes; a new client gets every one standing after `hello`.
  case mailWaiting(
    microspace: String, conversation: String?, count: Int, reason: HarnessMailReason)
  /// That mail no longer waits: posted, or gone.
  case mailCleared(microspace: String, conversation: String?)
  /// An anonymous harness's folders changed (fx-macroharness 0.14.0): every one it lists
  /// now, in order of location.
  case microspacesChanged(items: [HarnessMicrospace])

  // A session's own traffic, to its watchers.
  /// One line from the instance, exactly as it sent it, as compact JSON text.
  case event(session: HarnessSessionID, payload: String)
  /// Free text from the instance: a line of its stderr, or a stdout line not JSON.
  case diagnostic(session: HarnessSessionID, text: String)
  /// A watcher answered the gate named (`prompt`, `approve`, `reply`, `shell`): close it.
  case gateResolved(session: HarnessSessionID, gate: String)

  /// The account's usage limits (fx-microprotocol 1.109.0, `docs/usage-limits.md`,
  /// "Account-wide"): sent to every connected client, watcher or not, once after `hello`
  /// and again on each newer set; no `session`. `payload` is the line itself as compact
  /// JSON text, exactly MICA's `usage-limits` event, for MicroProtocol's `MicaMessage` to
  /// decode (`MicaUsageLimits`; `supersedes` says which set is newer).
  case usageLimits(payload: String)

  /// Every Claude account's last figures (fx-microprotocol's `docs/emergency-provider.md`, "The
  /// accounts' figures"): top-level to every client, a last value replayed on attach like
  /// `pacing`; no `session`. `payload` is the line itself as compact JSON text, for
  /// MicroProtocol's `ClaudeAccounts(line:)` to decode. The gauge rule: a client reads this when
  /// it has seen one, and `usageLimits` otherwise (an older harness sends only that).
  case claudeAccounts(payload: String)

  /// A microspace's scheduled prompts (fx-microprotocol 7.20.0, `docs/scheduled-prompts.md`):
  /// top-level to every client, one per microspace, the last value replayed on attach; an empty
  /// list clears the microspace's row. A prompt with no `id` is skipped, the rest kept.
  case scheduledPrompts(microspace: String, prompts: [ScheduledPrompt])

  /// Every declared process of the macrospace (maha's `docs/protocol.md`, "Declared
  /// processes"; feature `processes`): top-level to every client, whole on each change and to
  /// a new client after the tree; no `session`. An item lacking its `name`, `microspace` or
  /// `state` is skipped, the rest kept. An empty list is an empty `items`.
  case processes([HarnessDeclaredProcess])

  /// The account's extra usage (fx-microprotocol 6.9.0, `docs/usage-limits.md`, "The
  /// extra-usage spend"): account-wide like `usageLimits`, sent after `hello` and on each
  /// newer set; no `session`. Decoded here (`UsageSpend`; `keeping(_:over:)` says which is
  /// newer), as a session's own `usage-spend` event decodes in MicroProtocol.
  case usageSpend(UsageSpend)

  /// The pacer's state (fx-microprotocol 6.16.0, `docs/pacing.md`): at the top level, to every
  /// client, a last value like `usageSpend`, replayed on attach; no `session`. An older harness
  /// never sends it, so a client with none shows no pacer state. See `Pacing.showsLine`.
  case pacing(Pacing)

  /// Answers `place`: the harness took the place (or its withdrawal).
  case placeSet(req: String?)

  /// To the local client: a remote device offers its place, and the user may make it the
  /// source (the app asks, and answers with `placeSource`). `deviceName` is its model.
  case placeOffered(device: String, deviceName: String)

  /// The agents' place changed (the design's maha wire): the new `place`, or nil with `why`
  /// (`stale`, `off`) when it is withdrawn. A frame whose place is invalid is skipped.
  case placeChanged(place: Place?, why: PlaceGone?)

  /// Answers `place-source` (assumed to echo `req` and the device chosen; the reply is not
  /// yet specified): `device` is nil when none is the source.
  case placeSourceSet(req: String?, device: String?)

  /// Answers `watch-output-ticks`: the harness will send `output-ticks`.
  case watchingOutputTicks(req: String?)

  /// The Red Alert that is on, or nil when none is (item 093438): to every client, on connect
  /// and on each change; no `session`. A last value, like `pacing`.
  case redAlert(RedAlert?)

  /// Answers a `red-alert` request: `ok`, and `detail` for a human.
  case redAlertAnswer(req: String?, ok: Bool, detail: String)

  /// Once a second at most, to a client that asked: the sessions (folder or file agents') that
  /// sent MICA output since the last tick. Not numbered, so it never counts towards a resume
  /// (`HarnessStreamLine.countsTowardsResume`). A tick lost in a drop only loses a spin.
  /// `workers` are the ids of shells and commands that wrote output (empty from an older maha).
  case outputTicks(sessions: [HarnessSessionID], workers: [String] = [])

  /// While any agent is still compacting for a `prepare-cold` (133819): "compacting N of M".
  /// To every client; a frame without both counts is skipped.
  case prepareColdProgress(done: Int, total: Int)

  /// The answer to the client's `prepare-cold`, with the counts.
  case prepareColdAnswer(PrepareColdAnswer)

  /// A type this client doesn't know, or a known one without its fields: skipped.
  case unknown(type: String)

  /// To the stdio client alone: an agent wants a token for the MCP server `key` (its canonical
  /// URL). `oauth` is the config's settings as JSON text (opaque here), `scope` nil when none.
  /// Answered with `HarnessRequest.mcpToken`. Not numbered.
  case mcpTokenWanted(
    key: String, server: String, url: String, oauth: String, reason: McpTokenReason,
    scope: String?)

  /// To the stdio client alone: an agent's `/mcp login` for the server `key`.
  case mcpLoginAsked(key: String, server: String)

  /// To the stdio client alone: an agent's `/mcp logout` for the server `key`.
  case mcpLogoutAsked(key: String, server: String)

  /// The correlation token a reply echoes; nil for anything else.
  public var req: String? {
    switch self {
    case .sessions(let req, _), .started(let req, _, _, _, _), .attached(let req, _, _, _),
      .detached(let req, _), .stopped(let req, _), .pong(let req), .shared(let req, _),
      .unshared(let req), .microspaces(let req, _), .queued(let req, _, _),
      .unqueued(let req, _, _), .folderAdded(let req, _), .folderRemoved(let req, _),
      .pushRegistered(let req), .pushUnregistered(let req), .focused(let req, _),
      .labelled(let req, _, _), .pausing(let req, _), .unpaused(let req, _),
      .dismissed(let req, _, _), .decided(let req, _, _, _),
      .agentRestarting(let req, _, _), .agentStopping(let req, _, _),
      .microspaceMade(let req, _, _),
      .folders(let req, _, _), .relinked(let req, _, _, _), .rescanned(let req, _, _, _),
      .agentAttached(let req, _, _, _), .agentDetached(let req, _, _),
      .attachRefused(let req, _, _, _), .newAgentMade(let req, _, _, _),
      .error(let req, _, _, _),
      .scratchMade(let req, _, _, _), .scratchNoteMade(let req, _, _, _),
      .scratchRefused(let req, _, _),
      .dirListing(let req, _, _, _), .historyPage(let req, _, _, _, _),
      .browseRefused(let req, _, _), .conversationRemoved(let req, _, _, _, _),
      .conversationArchived(let req, _, _, _, _),
      .conversations(let req, _), .nominated(let req, _, _),
      .conversationRenamed(let req, _, _, _, _, _),
      .placeSet(let req), .placeSourceSet(let req, _), .watchingOutputTicks(let req),
      .redAlertAnswer(let req, _, _):
      req
    default: nil
    }
  }

  /// The session the line is about, when it names one.
  public var session: HarnessSessionID? {
    switch self {
    case .started(_, let session, _, _, _), .attached(_, let session, _, _),
      .detached(_, let session), .stopped(_, let session), .sessionStarted(let session, _, _, _),
      .sessionUpdated(let session, _), .sessionEnding(let session, _), .sessionEnded(let session, _, _), .event(let session, _),
      .diagnostic(let session, _), .gateResolved(let session, _), .queued(_, let session, _),
      .unqueued(_, let session, _), .labelled(_, let session, _), .pausing(_, let session),
      .unpaused(_, let session), .dismissed(_, let session, _),
      .decided(_, let session, _, _), .agentRestarting(_, let session, _),
      .agentStopping(_, let session, _):
      session
    case .error(_, let session, _, _): session
    case .showWindow(let session): session
    case .mcpTokenWanted, .mcpLoginAsked, .mcpLogoutAsked,
      .usageLimits, .claudeAccounts, .scheduledPrompts, .processes, .usageSpend, .pacing, .placeSet, .placeOffered,
      .placeChanged, .placeSourceSet, .watchingOutputTicks, .outputTicks, .redAlert, .redAlertAnswer,
      .prepareColdProgress, .prepareColdAnswer, .hello, .sessions, .pong, .shared, .unshared, .microspaces, .mailWaiting, .mailCleared,
      .folderAdded, .folderRemoved, .microspacesChanged, .unknown, .pushRegistered,
      .pushUnregistered, .microspaceMade, .folders, .relinked, .rescanned, .agentAttached, .agentDetached,
      .attachRefused, .newAgentMade,
      .scratchRefused, .dirListing, .historyPage, .browseRefused, .conversationRemoved,
      .conversationArchived, .conversations, .nominated, .conversationRenamed:
      nil
    // The new agent's: the requester attaches to it as it would to a `started` one.
    case .scratchMade(_, _, _, let session), .scratchNoteMade(_, _, _, let session): session
    // The client's own focus, not the session's traffic: no handle should hear it.
    case .focused: nil
    }
  }

  /// The message on `line`; nil when the line isn't a JSON object with a string `type`
  /// (the harness's stdout carries nothing else).
  public init?(line: String) {
    guard let data = line.data(using: .utf8),
      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let type = object["type"] as? String
    else { return nil }
    self = Self.decode(type: type, Fields(object)) ?? .unknown(type: type)
  }

  private static func decode(type: String, _ f: Fields) -> HarnessMessage? {
    let req = f.string("req")
    switch type {
    case "hello":
      guard let p = f.int("protocol"), let version = f.string("version"),
        let client = f.int("client"), let kinds = f.strings("kinds")
      else { return nil }
      // `root` is absent from an anonymous harness's hello.
      return .hello(
        protocolVersion: p, version: version, kinds: kinds,
        root: f.string("root") ?? "", client: client)
    case "sessions":
      guard let items = f.objects("sessions") else { return nil }
      let list = items.compactMap { item -> HarnessSessionInfo? in
        let i = Fields(item)
        guard let session = i.string("session"), let kind = i.string("kind"),
          let location = i.string("location"), let watchers = i.int("watchers")
        else { return nil }
        return HarnessSessionInfo(
          session: session, kind: kind, location: location, watchers: watchers,
          pid: i.int("pid").map(Int32.init), summary: i.summary("summary"))
      }
      return .sessions(req: req, sessions: list)
    case "agent-attached":
      let named = { (key: String) in f.string(key).flatMap { $0.isEmpty ? nil : $0 } }
      return .agentAttached(
        req: req, agent: named("agent"), path: named("path"), package: named("package"))
    case "agent-detached":
      let named = { (key: String) in f.string(key).flatMap { $0.isEmpty ? nil : $0 } }
      return .agentDetached(req: req, agent: named("agent"), package: named("package"))
    case "new-agent-made":
      let named = { (key: String) in f.string(key).flatMap { $0.isEmpty ? nil : $0 } }
      return .newAgentMade(
        req: req, location: named("location"), path: named("path"),
        conversation: named("conversation"))
    case "started", "attached":
      guard let session = f.string("session"), let kind = f.string("kind"),
        let location = f.string("location")
      else { return nil }
      return type == "started"
        ? .started(
          req: req, session: session, kind: kind, location: location,
          pid: f.int("pid").map(Int32.init))
        : .attached(req: req, session: session, kind: kind, location: location)
    case "detached": return f.string("session").map { .detached(req: req, session: $0) }
    case "stopped": return f.string("session").map { .stopped(req: req, session: $0) }
    case "pong": return .pong(req: req)
    case "shared": return f.int("port").map { .shared(req: req, port: $0) }
    case "unshared": return .unshared(req: req)
    case "queued", "unqueued":
      guard let session = f.string("session"), let id = f.string("id") else { return nil }
      return type == "queued"
        ? .queued(req: req, session: session, id: id)
        : .unqueued(req: req, session: session, id: id)
    case "microspaces": return f.microspaces("items").map { .microspaces(req: req, items: $0) }
    case "microspaces-changed": return f.microspaces("items").map { .microspacesChanged(items: $0) }
    case "folder-added": return f.string("location").map { .folderAdded(req: req, location: $0) }
    case "folder-removed":
      return f.string("location").map { .folderRemoved(req: req, location: $0) }
    case "push-registered": return .pushRegistered(req: req)
    case "push-unregistered": return .pushUnregistered(req: req)
    case "focused": return .focused(req: req, session: f.string("session"))
    case "labelled":
      guard let session = f.string("session"), let paused = f.bool("paused") else { return nil }
      return .labelled(req: req, session: session, paused: paused)
    case "pausing": return f.string("session").map { .pausing(req: req, session: $0) }
    case "unpaused": return f.string("session").map { .unpaused(req: req, session: $0) }
    case "dismissed":
      guard let session = f.string("session"), let ask = f.string("ask") else { return nil }
      return .dismissed(req: req, session: session, ask: ask)
    case "agent-restarting", "agent-stopping":
      guard let session = f.string("session"),
        let was = f.string("was").flatMap(HarnessAgentWas.init(rawValue:))
      else { return nil }
      return type == "agent-restarting"
        ? .agentRestarting(req: req, session: session, was: was)
        : .agentStopping(req: req, session: session, was: was)
    case "decided":
      guard let session = f.string("session"), let ask = f.string("ask"),
        let decision = f.string("decision").flatMap(HarnessDecision.init(rawValue:))
      else { return nil }
      return .decided(req: req, session: session, ask: ask, decision: decision)
    case "microspace-made":
      guard let location = f.string("location"), let address = f.string("address") else {
        return nil
      }
      return .microspaceMade(req: req, location: location, address: address)
    case "folders":
      guard let location = f.string("location"), let folders = f.folders("folders") else {
        return nil
      }
      return .folders(req: req, location: location, folders: folders)
    case "relinked":
      guard let conversation = f.string("conversation"), let location = f.string("location"),
        let path = f.string("path")
      else { return nil }
      return .relinked(req: req, conversation: conversation, location: location, path: path)
    case "rescanned":
      guard let location = f.string("location"), let agents = f.int("agents"),
        let notices = f.int("notices")
      else { return nil }
      return .rescanned(req: req, location: location, agents: agents, notices: notices)
    case "scratch-made":
      guard let location = f.string("location"), let name = f.string("name"),
        let session = f.string("session")
      else { return nil }
      return .scratchMade(req: req, location: location, name: name, session: session)
    case "scratch-note-made":
      guard let path = f.string("path"), let location = f.string("location"),
        let id = f.string("id")
      else { return nil }
      return .scratchNoteMade(req: req, path: path, location: location, session: id)
    case "scratch-refused":
      guard let reason = f.string("reason"), let message = f.string("message") else {
        return nil
      }
      return .scratchRefused(req: req, reason: ScratchRefusal(wire: reason), message: message)
    case "dir-listing":
      guard let microspace = f.string("microspace"), let path = f.string("path"),
        let entries = f.dirEntries("entries")
      else { return nil }
      return .dirListing(req: req, microspace: microspace, path: path, entries: entries)
    case "history-page":
      // `before` is absent on the last page; `more` is always sent.
      guard let conversation = f.string("conversation"), let entries = f.jsonObjects("entries"),
        let more = f.bool("more")
      else { return nil }
      let before = f.string("before").flatMap { $0.isEmpty ? nil : $0 }
      return .historyPage(
        req: req, conversation: conversation, entries: entries, before: before, more: more)
    case "browse-refused":
      guard let reason = f.string("reason"), let message = f.string("message") else {
        return nil
      }
      return .browseRefused(req: req, reason: BrowseRefusal(wire: reason), message: message)
    case "conversation-removed":
      guard let location = f.string("location"), let conversation = f.string("conversation"),
        let cleared = f.bool("mail_recipient_cleared")
      else { return nil }
      return .conversationRemoved(
        req: req, location: location, conversation: conversation, mailRecipientCleared: cleared,
        bin: f.string("bin").flatMap { $0.isEmpty ? nil : $0 })
    case "conversation-archived":
      guard let location = f.string("location"), let conversation = f.string("conversation"),
        let archived = f.string("archived"), let cleared = f.bool("mail_recipient_cleared")
      else { return nil }
      return .conversationArchived(
        req: req, location: location, conversation: conversation, archived: archived,
        mailRecipientCleared: cleared)
    case "conversations":
      // Without `items` it's no list (a client keeps its last one), not an empty one.
      guard let items = f.object["items"] as? [[String: Any]] else { return nil }
      return .conversations(req: req, items: items.compactMap(HarnessConversation.init(object:)))
    case "nominated":
      guard let location = f.string("location"), let conversation = f.string("conversation")
      else { return nil }
      return .nominated(req: req, location: location, conversation: conversation)
    case "conversation-renamed":
      // `renamed` is empty while the rename is pending; `pending` is left out when false.
      guard let location = f.string("location"), let conversation = f.string("conversation"),
        let renamed = f.string("renamed"), let stamp = f.string("stamp")
      else { return nil }
      return .conversationRenamed(
        req: req, location: location, conversation: conversation, renamed: renamed,
        stamp: stamp, pending: f.bool("pending") ?? false)
    case "error":
      guard let message = f.string("message") else { return nil }
      if let fileAgent = f.string("file_agent"), !fileAgent.isEmpty {
        return .attachRefused(
          req: req, message: message, reason: f.string("reason"), fileAgent: fileAgent)
      }
      return .error(
        req: req, session: f.string("session"), message: message, reason: f.string("reason"))
    case "session-started":
      guard let session = f.string("session"), let kind = f.string("kind"),
        let location = f.string("location")
      else { return nil }
      return .sessionStarted(
        session: session, kind: kind, location: location, summary: f.summary("summary"))
    case "show-window":
      return f.string("session").map { .showWindow(session: $0) }
    case "session-updated":
      guard let session = f.string("session"), let summary = f.summary("summary") else {
        return nil
      }
      return .sessionUpdated(session: session, summary: summary)
    case "session-ending":
      guard let session = f.string("session"), let reason = f.string("reason") else { return nil }
      return .sessionEnding(
        session: session,
        reason: HarnessEndReason(wire: reason, replacedBy: f.string("replaced_by")))
    case "session-ended":
      guard let session = f.string("session"), let reason = f.string("reason") else { return nil }
      return .sessionEnded(
        session: session, reason: HarnessEndReason(wire: reason, replacedBy: f.string("replaced_by")),
        code: f.int("code").map(Int32.init))
    case "mail-waiting":
      guard let microspace = f.string("microspace"), let count = f.int("count"),
        let reason = f.string("reason")
      else { return nil }
      return .mailWaiting(
        microspace: microspace, conversation: f.string("conversation"), count: count,
        reason: HarnessMailReason(wire: reason))
    case "mail-cleared":
      return f.string("microspace").map {
        .mailCleared(microspace: $0, conversation: f.string("conversation"))
      }
    case "event":
      guard let session = f.string("session"), let payload = f.object["payload"],
        let text = Self.compact(payload)
      else { return nil }
      return .event(session: session, payload: text)
    case "usage-limits":
      return Self.compact(f.object).map { .usageLimits(payload: $0) }
    case "scheduled-prompts":
      guard let microspace = f.string("microspace") else { return nil }
      let items = f.objectsSkippingOthers("prompts") ?? []
      return .scheduledPrompts(
        microspace: microspace, prompts: items.compactMap { ScheduledPrompt(object: $0) })
    case "processes":
      let items = f.objectsSkippingOthers("items") ?? []
      return .processes(items.compactMap { HarnessDeclaredProcess(object: $0) })
    case "claude-accounts":
      return Self.compact(f.object).map { .claudeAccounts(payload: $0) }
    case "usage-spend":
      return UsageSpend(object: f.object).map { .usageSpend($0) }
    case "pacing":
      // Every field is optional: an empty event is a `Pacing` that shows no line.
      return .pacing(Pacing(object: f.object))
    case "place-set": return .placeSet(req: req)
    case "red-alert":
      // `alert` is an object, or null (or absent) when none is on; a garbled one reads as off.
      return .redAlert((f.object["alert"] as? [String: Any]).flatMap { RedAlert(object: $0) })
    case "red-alert-answer":
      return .redAlertAnswer(req: req, ok: f.bool("ok") ?? false, detail: f.string("detail") ?? "")
    case "place-offered":
      guard let device = f.string("device"), let name = f.string("device_name") else { return nil }
      return .placeOffered(device: device, deviceName: name)
    case "place-changed":
      if let object = f.object["place"] as? [String: Any] {
        guard let place = Place(object: object), place.isValid else { return nil }
        return .placeChanged(place: place, why: nil)
      }
      guard f.object["place"] is NSNull else { return nil }
      return .placeChanged(place: nil, why: PlaceGone(wire: f.string("why") ?? "off"))
    case "place-source":
      return .placeSourceSet(req: req, device: f.string("device"))
    case "watching-output-ticks":
      return .watchingOutputTicks(req: req)
    case "prepare-cold-progress":
      guard let done = f.int("done"), let total = f.int("total") else { return nil }
      return .prepareColdProgress(done: done, total: total)
    case "prepare-cold-answer":
      return .prepareColdAnswer(PrepareColdAnswer(object: f.object))
    case "output-ticks":
      guard let list = f.object["sessions"] as? [Any] else { return nil }
      let workers = (f.object["workers"] as? [Any])?.compactMap { $0 as? String } ?? []
      return .outputTicks(sessions: list.compactMap { $0 as? String }, workers: workers)
    case "mcp-token-wanted":
      guard let key = f.string("key"), let server = f.string("server"),
        let url = f.string("url"), let oauth = f.object["oauth"] as? [String: Any],
        let data = try? JSONSerialization.data(
          withJSONObject: oauth, options: [.sortedKeys, .withoutEscapingSlashes])
      else { return nil }
      return .mcpTokenWanted(
        key: key, server: server, url: url, oauth: String(decoding: data, as: UTF8.self),
        reason: McpTokenReason(wire: f.string("reason") ?? ""), scope: f.string("scope"))
    case "mcp-login-asked":
      guard let key = f.string("key"), let server = f.string("server") else { return nil }
      return .mcpLoginAsked(key: key, server: server)
    case "mcp-logout-asked":
      guard let key = f.string("key"), let server = f.string("server") else { return nil }
      return .mcpLogoutAsked(key: key, server: server)
    case "diagnostic":
      guard let session = f.string("session"), let text = f.string("text") else { return nil }
      return .diagnostic(session: session, text: text)
    case "gate-resolved":
      guard let session = f.string("session"), let gate = f.string("gate") else { return nil }
      return .gateResolved(session: session, gate: gate)
    default: return nil
    }
  }

  /// A payload as compact JSON text, for the kind's own decoder.
  private static func compact(_ value: Any) -> String? {
    guard
      let data = try? JSONSerialization.data(
        withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes])
    else { return nil }
    return String(decoding: data, as: UTF8.self)
  }

  /// Typed reads of a decoded object. JSONSerialization hands numbers and booleans over
  /// as NSNumber, so `int` checks it didn't get a boolean.
  struct Fields {
    let object: [String: Any]
    init(_ object: [String: Any]) { self.object = object }

    func string(_ key: String) -> String? { object[key] as? String }

    /// A list of strings; nil when absent or not one.
    func strings(_ key: String) -> [String]? { object[key] as? [String] }

    /// A list of objects; nil when absent or not one.
    func objects(_ key: String) -> [[String: Any]]? { object[key] as? [[String: Any]] }

    /// A list, keeping its objects and dropping any other element; nil when absent or not a
    /// list. A list of workers loses only the half-formed one, not the whole list.
    func objectsSkippingOthers(_ key: String) -> [[String: Any]]? {
      (object[key] as? [Any])?.compactMap { $0 as? [String: Any] }
    }

    /// A JSON `true` or `false`; nil when absent or not a boolean (a number isn't one).
    func bool(_ key: String) -> Bool? {
      guard let number = object[key] as? NSNumber, number.isBoolean else { return nil }
      return number.boolValue
    }

    /// A `dir-listing`'s entries; nil without the list. An entry lacking its name, kind,
    /// size or modified time (all always sent) is skipped.
    func dirEntries(_ key: String) -> [HarnessDirEntry]? {
      objects(key)?.compactMap { item in
        let i = Fields(item)
        guard let name = i.string("name"), let kind = i.string("kind"), let size = i.int("size"),
          let modified = i.string("modified")
        else { return nil }
        return HarnessDirEntry(
          name: name, kind: HarnessDirKind(wire: kind), size: size, modified: modified)
      }
    }

    /// A list of objects, each as compact JSON text with sorted keys; nil without the list.
    func jsonObjects(_ key: String) -> [String]? {
      objects(key)?.compactMap { item in
        (try? JSONSerialization.data(
          withJSONObject: item, options: [.sortedKeys, .withoutEscapingSlashes]))
          .map { String(decoding: $0, as: UTF8.self) }
      }
    }

    func int(_ key: String) -> Int? {
      guard let number = object[key] as? NSNumber, !number.isBoolean else { return nil }
      return number.intValue
    }

    /// A JSON number (epoch seconds, say); nil when absent or not one (a boolean isn't).
    func double(_ key: String) -> Double? {
      guard let number = object[key] as? NSNumber, !number.isBoolean else { return nil }
      return number.doubleValue
    }

    /// A `microspaces` list; nil without the list. Each item's location and name are
    /// always sent (one lacking either is skipped); `plain` (an anonymous harness's folder
    /// with no `.microspace/`), `scratch`, `recipient`, `nominated` and `title` are sent
    /// only when they say something, so they stay optional.
    func microspaces(_ key: String) -> [HarnessMicrospace]? {
      objects(key)?.compactMap { item in
        let i = Fields(item)
        guard let location = i.string("location"), let name = i.string("name") else { return nil }
        return HarnessMicrospace(
          location: location, name: name,
          plain: i.object["plain"] as? Bool ?? false,
          recipient: i.string("recipient").flatMap { $0.isEmpty ? nil : $0 },
          nominated: i.object["nominated"] as? Bool,
          scratch: i.object["scratch"] as? Bool ?? false,
          title: i.string("title").flatMap { $0.isEmpty ? nil : $0 })
      }
    }

    /// A `folders` list; nil without the list. Each item's name, location and `eligible`
    /// are always sent (one lacking any is skipped); `reason` is sent only when it isn't.
    func folders(_ key: String) -> [HarnessFolder]? {
      objects(key)?.compactMap { item in
        let i = Fields(item)
        guard let location = i.string("location"), let name = i.string("name"),
          let eligible = i.bool("eligible")
        else { return nil }
        return HarnessFolder(
          name: name, location: location, eligible: eligible,
          reason: i.string("reason").flatMap { $0.isEmpty ? nil : $0 })
      }
    }

    func summary(_ key: String) -> HarnessSessionSummary? {
      (object[key] as? [String: Any]).map(HarnessSessionSummary.init(object:))
    }
  }
}

extension NSNumber {
  /// True for a JSON `true`/`false` rather than a number. Foundation backs booleans with
  /// a distinct CFBoolean on Darwin; on Linux the objCType says "c" (char) for them.
  var isBoolean: Bool {
    #if canImport(Darwin)
      return CFGetTypeID(self) == CFBooleanGetTypeID()
    #else
      return String(cString: objCType) == "c"
    #endif
  }
}

/// Why a scratch request was refused (`scratch-refused`'s `reason`; mitp `docs/scratch.md`).
public enum ScratchRefusal: Equatable, Hashable, Sendable {
  /// The microspace isn't a scratch one (moved out already, inside one, or never one).
  case notScratch
  /// The move's target exists.
  case exists
  /// The move's macrospace isn't one the harness serves.
  case notServed
  /// A name that makes no folder name, or a move's name that isn't a folder within the
  /// macrospace (its parent missing, or inside a microspace).
  case badName
  /// A step failed on disk; the message says how far it got.
  case failed
  /// A reason this build doesn't know.
  case other(String)

  public init(wire: String) {
    switch wire {
    case "not-scratch": self = .notScratch
    case "exists": self = .exists
    case "not-served": self = .notServed
    case "bad-name": self = .badName
    case "failed": self = .failed
    default: self = .other(wire)
    }
  }
}
