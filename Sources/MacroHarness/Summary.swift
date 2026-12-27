import Foundation
import MacsSharedCore

/// What a session is doing, as its kind sums it up (fx-macroharness 0.7.0, `docs/protocol.md`,
/// "Summaries"): enough for a list of sessions without attaching to each. It comes in
/// `sessions`, on `session-started`, and in each `session-updated`, which reaches every
/// client, watcher or not. Each one replaces the last whole; an absent field is unknown or
/// doesn't apply, and a field this build doesn't know is ignored (a kind may add fields).
///
/// MacsSharedCore's `SessionStatusKind(harnessState:activity:)` reads an agent's as the
/// status both apps colour a row with.
public struct HarnessSessionSummary: Equatable, Hashable, Sendable {
  // An agent's.
  /// An agent's: `working` (a turn in progress), `paused` (MICA away), `idle` (at its
  /// prompt), `waiting` (on an answer to MICA's question) or `approval` (on an approval);
  /// nil while MICA starts up.
  public var state: String?
  /// MICA's last `title.activity`: `working`, `idle`, `away`, `question`, `approval`.
  public var activity: String?
  /// The gate open now, unanswered: `prompt`, `approve`, `reply`, `shell`.
  public var gate: String?
  /// The conversation's id, its short name.
  public var title: String?
  /// The conversation's stamp.
  public var conversation: String?
  /// The provider's name.
  public var provider: String?
  /// The working directory: an agent's as MICA reports it, or a terminal's shell's,
  /// absolute (from OSC 7), when the shell reports it.
  public var cwd: String?
  /// An agent's home directory (fx-microprotocol 6.8.0, `docs/agent-home.md`), in
  /// `WorkdirForm`'s form, always sent by a harness that knows it (the default too); nil
  /// from an older one or for a terminal. It places no row: the package does.
  public var home: String?
  /// The agent's package, `<slug>.agent/` (fx-microprotocol 6.11.0, `docs/agent-packages.md`),
  /// relative to the microspace's root, without a trailing slash; nil from an older harness,
  /// for a terminal, and for an agent with no package yet. A file agent's sits beside its file.
  public var package: String?
  /// The file the agent is attached to: the package's `about` in `agent.json`, a file name
  /// beside the package (design 084222); nil for a detached agent, an older harness, and an
  /// `about` that is not a string. Set means attached.
  public var about: String?
  /// A file agent whose file is gone and found nowhere (`lost`, 6.11.0): what `orphaned` was.
  /// False when absent; a harness part way through a migration may send both.
  public var lost: Bool
  /// A package that is a second one with an existing stamp (`copy`, 6.11.0), told from the
  /// original (the one at the place the harness knows) by its notice. False when absent.
  public var copy: Bool
  /// The folder agent that lost a name clash (`clash`, 6.11.0): it has no name to answer to,
  /// and is reached by its stamp until renamed. False when absent.
  public var clash: Bool
  /// The model tier the agent pins (`large`, `small`, ...; fx-microprotocol 6.8.0,
  /// `docs/model-tiers.md`); nil when it pins none, or from an older harness.
  public var tier: String?
  /// The Claude account the agent runs on (fx-microprotocol 6.17.0, `docs/claude-accounts.md`);
  /// nil when left out. Untrusted: control characters dropped, cut to 32 (`UntrustedText`).
  public var account: String?
  /// The provider's name as a person reads it (`provider_display_name`, fx-microprotocol
  /// 7.17.0, `docs/provider-display-names.md`); nil when left out. Untrusted: control
  /// characters dropped, cut to `UntrustedText.displayNameMax`.
  public var providerDisplayName: String?
  /// The model's whole id (`model`, 7.17.0); a reader shows its last `/` segment. Nil when
  /// left out. Untrusted, cut to `UntrustedText.modelMax`.
  public var model: String?
  /// What the agent will start with (`starts_with`, fx-microprotocol `docs/starts-with.md`):
  /// sent on a file session's summary only while its `agent` is `asleep` (beside the top-level
  /// `starred`, which `isStarred` holds), from one read of the conversation's `meta.json`; nil
  /// when awake (the live ones are under `agentSummary`), for an orphan, and from an older
  /// harness.
  public var startsWith: HarnessStartsWith?
  /// The agent runs on the emergency provider now (`emergency`, fx-microprotocol
  /// `docs/emergency-provider.md`; sent only when true, copied from `provider-changed`). False
  /// when absent.
  public var emergency: Bool
  /// A tool call is open while the agent works (`tool`, item 140832; sent only when true). False
  /// when absent, and from an older harness. A front end applies its own one-second threshold
  /// before it shows the tool look (`WorkingCogLook`).
  public var tool: Bool
  /// The oldest open call, named (`open_call`, item 114832; sent only beside `tool: true`): the
  /// words "Tool running: NAME" and the click that reveals its row. Nil when absent, from an older
  /// harness, or when its tool name or call id is not valid.
  public var openCall: OpenCall?
  /// The emergency provider the agent's microspace names (`emergency_provider`, `fireworks`);
  /// nil when none is set, so a front end doesn't offer the switch. Untrusted: control
  /// characters dropped, cut to 32 (`UntrustedText`).
  public var emergencyProvider: String?
  /// A note on where the harness put the agent (`placed`), like `moved from tools/inner/notes.md:
  /// it is in a nested microspace`; nil when none. Untrusted: control characters dropped, cut to
  /// `HarnessPlacedNote.maxLength`.
  public var placed: String?
  /// How many macromail messages wait for its conversation, or were posted to it
  /// (fx-macroharness 0.8.0, "Mail prompting"); nil when none.
  public var mail: Int?
  /// The lines waiting for its next `prompt` gates, oldest first (fx-macroharness 0.8.1,
  /// "The on-idle queue"); empty when none.
  public var queued: [HarnessQueuedLine]
  /// A `pause` is going (fx-macroharness 1.5.0, "Pausing"): the harness's blank Enters,
  /// until MICA's `away` makes `state` `paused`. False when absent.
  public var pausing: Bool
  /// The agent is paused, at its prompt, and its MICA takes `unpause` (6.32.0): enable the
  /// Unpause control on this, not on guessing versions. False when absent, which is also an
  /// older MICA, kept greyed until it restarts; check `HarnessClient.canUnpause` too.
  public var canUnpause: Bool
  /// The id of the session's open ask once some client dismissed it (`dismiss`, 6.32.0); nil
  /// when there is none, or the ask ended or another replaced it. The ask still waits: a row
  /// marks it seen, and a Mac withdraws its banner for this id.
  public var dismissed: String?

  // A terminal's.
  /// Its size.
  public var rows: Int?
  public var cols: Int?
  /// The id of the client in control of the size, as `hello`'s `client` gives each
  /// client its own; nil when no one has it (or the kind gives none).
  public var controller: Int?
  /// Its paused label (fx-macroharness 1.5.0, "Pausing"), which any client sets or clears
  /// with `label` and the harness clears when the shell works again; nil for another kind.
  public var paused: Bool?
  /// A command is running: from the shell's OSC 133;B to the next prompt's OSC 7
  /// (fx-macroharness 1.5.0); always false for a shell that sends neither. nil for
  /// another kind.
  public var running: Bool?

  // The mover's.
  /// How many messages it holds now.
  public var held: Int?

  // A viewer's.
  /// The file it shows, relative to its microspace's root, `/`-separated. Its `state`
  /// is the viewer protocol's (`ok`, `missing`, `refused`, `too-large`, `error`).
  public var path: String?
  /// The location of the microspace holding the file (fx-macroharness 1.0.0): a
  /// viewer's own location is the file's folder, so this is what `path` is relative to.
  public var microspace: String?

  // An editor's (fx-macroharness 1.9.0), beside `path`, `microspace` and `state` (the
  // editor protocol's last `editor-state`: `merging`, `missing`, `save-failed`, ...).
  /// Edits wait to be saved (the text's revision past the file's); nil for another kind.
  public var unsaved: Bool?

  // A viewer's and an editor's, for the file's conversation (fx-macroharness 1.91.0, "File
  // sessions"), beside `conversation`, the file conversation's stamp (absent while the
  // file has none, until its first line makes one).
  /// `asleep` (no MICA runs for the file) or `awake` (MICA runs, from the first line
  /// until the file closes); nil for another kind.
  public var agent: String?
  /// While awake, the summary an agent session's would be (`state`, `gate`, `title`,
  /// ...); nil while asleep. Kept in an array, the one way a struct holds its own type.
  public var agentSummary: HarnessSessionSummary? {
    get { agentSummaries.first }
    set { agentSummaries = newValue.map { [$0] } ?? [] }
  }
  private var agentSummaries: [HarnessSessionSummary] = []

  /// The file's agent sleeps: a line wakes it.
  public var isAgentAsleep: Bool { agent == Self.asleep }
  /// The file's agent runs.
  public var isAgentAwake: Bool { agent == Self.awake }
  public static let asleep = "asleep"
  public static let awake = "awake"

  /// A `restart-agent` or `stop-agent` is under way for the file's (or the folder's) agent
  /// (hub 1.103.0): `restarting` or `stopped`; nil (absent) otherwise. `agent` is `asleep`
  /// or `awake` again once it is done. Kept as the hub's word, so a new one still decodes.
  public var agentEnding: String?
  /// A `restart-agent` is under way.
  public var isAgentRestarting: Bool { agentEnding == Self.restarting }
  /// A `stop-agent` is under way.
  public var isAgentStopping: Bool { agentEnding == Self.stoppedEnding }
  public static let restarting = "restarting"
  public static let stoppedEnding = "stopped"

  // A folder session's (an agent session with shells, fx-macroharness 1.92.0, "Folder
  // sessions: shells"; fx-microprotocol's `docs/shells.md`).
  /// Its open shells, in order (`1`, `2`, ..., then `!`); `[]` before shell 1 starts.
  /// Nil from a harness run `--no-shells`, a file session's agent, or another kind: no
  /// terminal.
  public var shells: [HarnessShell]?

  // An agent's, when it was started for an agent or for a purpose (fx-microprotocol 5.3.0,
  // `docs/agent-starting.md`): both are kept by code and stamp in its `meta.json`.
  /// Who started it: an agent's `CODE/NAME` address, or `"felix"` (`starterHuman`); nil when
  /// absent (an agent from before, or a kind with no starter).
  public var starter: String?
  /// What it is for, as its starter said; nil when absent. A name this build doesn't know
  /// reads as `other`.
  public var role: HarnessAgentRole?
  /// The role's name as the wire sent it (`role`), for any name, so a column can show what
  /// `role` folds into `other`; nil when absent, empty or `other` (`HarnessAgentRole.displayName`).
  public var roleName: String?
  /// The human starred the agent (`starred`, fx-microprotocol 6.5.0, `docs/star-agents.md`): the
  /// wire sends it only when true, so absent (and an older harness) reads as not starred. A
  /// file session's own summary never has it: its agent's does (`agentIsStarred`).
  public var isStarred: Bool
  /// The agent stays awake (`stay_awake`, fx-microprotocol's agent-flags doc; the 2026-11-27
  /// asleep design): a `pause` doesn't put it to sleep, so offer no Put to Sleep for it and
  /// let a bulk "Put Idle Agents to Sleep" skip it. The wire sends it only when true, so
  /// absent (and an older harness) reads as false. A file session's own summary never has
  /// it: its agent's does (`agentStaysAwake`).
  public var stayAwake: Bool
  /// The agent's MICA names the `stay-awake` feature, so a Stay Awake toggle works (the
  /// `/stay-awake-on` and `/stay-awake-off` lines): offer it only then. False when absent, which
  /// is also an older MICA, as `canUnpause`.
  public var canStayAwake: Bool
  /// The agent is a standing agent (`standing`, maha, `[agents] standing`; item 085817): like a
  /// kept-awake one, a window close doesn't stop it, so it comes back at the next launch. The
  /// wire sends it only when true, so absent (and an older harness) reads as false. A file
  /// session's own summary never has it: its agent's does (`agentIsStanding`).
  public var standing: Bool
  /// Why the agent is limited (`limit`, fx-microprotocol 6.6.0, `docs/limits.md`): kind,
  /// `resets_at` and `topup`; absent when it is not limited, and from an older harness. See
  /// `limitStatus` and `agentLimitStatus`.
  public var limit: LimitStatus?

  // An agent's, for a client that reads "what needs me" from the `sessions` list alone,
  // without attaching (CarPlay); both are absent from a harness that doesn't send them.
  /// The open, unanswered approval gate's command and ask id, so the phone can approve
  /// without the conversation's replay; nil once it is answered, after a MICA restart, and
  /// from an older harness.
  public var pending: HarnessPendingApproval?
  /// When MICA's last line came (every line but the history replay), so "nothing new for N
  /// minutes" is literally true; nil from an older harness, or for a value that isn't a
  /// date-time. See `secondsSinceOutput(now:)`.
  public var outputAt: Date?

  /// The agent's own progress bar (`set-progress`, fx-microprotocol's `docs/agent-progress.md`;
  /// 6.24.0): nil when it has none, from an older harness, and for a value that isn't an
  /// object with an integer `done`.
  public var progress: HarnessAgentProgress?

  /// Why an `idle` agent's next harness-started line waits (fx-microprotocol 6.16.0,
  /// `docs/pacing.md`): `held` as a string, `pace` for a slot. A field, not a state word, so an
  /// older app still reads `idle`. Not `held`, the mover's count: that is a number, and a
  /// string in `held` is no count. Nil when the harness left it out.
  public var paceHold: PaceHold?
  /// A stop asked of the agent (fx-microprotocol 7.1.0, `docs/agent-stop.md`): `pending` while
  /// its turn runs, `stopped` once it has ended. Nil when there is none, and from an older
  /// harness, which shows the agent as idle.
  public var stop: AgentStop?
  /// Reads `open_call`; nil when absent, not an object, or its tool (not a valid name) or call
  /// (empty, over 200 characters or with a control character; never cut) is missing. A `more` that is missing, not a number or negative is 0.
  static func openCall(from raw: Any?) -> OpenCall? {
    guard let object = raw as? [String: Any],
      let tool = object["tool"] as? String, OpenCall.isValidTool(tool),
      let call = object["call"] as? String, !call.isEmpty, call.count <= OpenCall.textMax,
      !call.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    else { return nil }
    let more = (object["more"] as? NSNumber).flatMap { $0.isBoolean ? nil : $0.intValue } ?? 0
    return OpenCall(tool: tool, call: call, more: max(0, more))
  }

  /// The agent's Level 3 state (`status`), which maha works out; nil from an older maha. A token
  /// this build doesn't know is `.unknown`. `agentStatus` falls back to today's fields.
  public var status: AgentStatus?

  /// The agent's Level 3 state: maha's `status` when it sent one, else worked out from `state`,
  /// `activity`, `paceHold`, `stop`, `limit`, `tool`, `mail` and `agentEnding`.
  public var agentStatus: AgentStatus {
    if let status { return status }
    let ending: RowIconLook.Ending? =
      isAgentRestarting ? .restarting : isAgentStopping ? .stopping : nil
    return AgentStatus(
      harnessState: state, activity: activity, held: paceHold, stop: stop, limit: limit,
      tool: tool, mail: mail, ending: ending)
  }

  // Every kind's.
  /// Some client has the session in focus (`on-screen`, fx-macroharness 1.2.0, "Phone
  /// notifications"): on screen somewhere, so no client banners it. False when absent.
  public var onScreen: Bool

  public init(
    state: String? = nil, activity: String? = nil, gate: String? = nil, title: String? = nil,
    conversation: String? = nil, provider: String? = nil, cwd: String? = nil,
    mail: Int? = nil, queued: [HarnessQueuedLine] = [], pausing: Bool = false,
    rows: Int? = nil, cols: Int? = nil, controller: Int? = nil, paused: Bool? = nil,
    running: Bool? = nil, held: Int? = nil,
    path: String? = nil, microspace: String? = nil, unsaved: Bool? = nil,
    agent: String? = nil, agentSummary: HarnessSessionSummary? = nil,
    shells: [HarnessShell]? = nil, onScreen: Bool = false, agentEnding: String? = nil,
    starter: String? = nil, role: HarnessAgentRole? = nil,
    pending: HarnessPendingApproval? = nil, outputAt: Date? = nil,
    progress: HarnessAgentProgress? = nil, canUnpause: Bool = false, dismissed: String? = nil,
    isStarred: Bool = false, home: String? = nil, tier: String? = nil, account: String? = nil, limit: LimitStatus? = nil,
    stayAwake: Bool = false, canStayAwake: Bool = false, standing: Bool = false,
    package: String? = nil, lost: Bool = false, copy: Bool = false, clash: Bool = false,
    about: String? = nil, paceHold: PaceHold? = nil, stop: AgentStop? = nil,
    startsWith: HarnessStartsWith? = nil, emergency: Bool = false,
    emergencyProvider: String? = nil, placed: String? = nil, tool: Bool = false,
    openCall: OpenCall? = nil, status: AgentStatus? = nil, providerDisplayName: String? = nil, model: String? = nil,
    roleName: String? = nil
  ) {
    self.roleName = HarnessAgentRole.displayName(roleName)
    self.providerDisplayName = providerDisplayName
    self.model = model
    self.status = status
    self.emergency = emergency
    self.tool = tool
    self.openCall = openCall
    self.emergencyProvider = emergencyProvider
    self.placed = placed
    self.startsWith = startsWith
    self.paceHold = paceHold
    self.stop = stop
    self.package = package
    self.about = about
    self.lost = lost
    self.copy = copy
    self.clash = clash
    self.stayAwake = stayAwake
    self.canStayAwake = canStayAwake
    self.standing = standing
    self.home = home
    self.tier = tier
    self.account = account
    self.isStarred = isStarred
    self.limit = limit
    self.canUnpause = canUnpause
    self.dismissed = dismissed
    self.progress = progress
    self.pending = pending
    self.outputAt = outputAt
    self.agentEnding = agentEnding
    self.starter = starter
    self.role = role
    self.state = state
    self.activity = activity
    self.gate = gate
    self.title = title
    self.conversation = conversation
    self.provider = provider
    self.cwd = cwd
    self.mail = mail
    self.queued = queued
    self.pausing = pausing
    self.rows = rows
    self.cols = cols
    self.controller = controller
    self.paused = paused
    self.running = running
    self.held = held
    self.path = path
    self.microspace = microspace
    self.unsaved = unsaved
    self.agent = agent
    self.shells = shells
    self.onScreen = onScreen
    self.agentSummary = agentSummary
  }

  /// The summary in a decoded JSON object; a field of the wrong type reads as absent.
  public init(object: [String: Any]) {
    let f = HarnessMessage.Fields(object)
    self.init(
      state: f.string("state"), activity: f.string("activity"), gate: f.string("gate"),
      title: f.string("title"), conversation: f.string("conversation"),
      provider: f.string("provider"), cwd: f.string("cwd"), mail: f.int("mail"),
      queued: (object["queued"] as? [[String: Any]] ?? []).compactMap(
        HarnessQueuedLine.init(object:)),
      pausing: f.bool("pausing") ?? false,
      rows: f.int("rows"),
      cols: f.int("cols"), controller: f.int("controller"), paused: f.bool("paused"),
      running: f.bool("running"), held: f.int("held"),
      path: f.string("path"), microspace: f.string("microspace"), unsaved: f.bool("unsaved"),
      agent: f.string("agent"),
      agentSummary: (object["agent_summary"] as? [String: Any]).map(HarnessSessionSummary.init(object:)),
      shells: (object["shells"] as? [[String: Any]]).map { $0.compactMap(HarnessShell.init(object:)) },
      onScreen: object["on-screen"] as? Bool ?? false,
      agentEnding: f.string("agent_ending"), starter: f.string("starter"),
      role: f.string("role").map(HarnessAgentRole.init(wire:)),
      pending: (object["pending"] as? [String: Any]).flatMap(HarnessPendingApproval.init(object:)),
      outputAt: f.string("output_at").flatMap(HarnessDateTime.date(from:)),
      progress: (object["progress"] as? [String: Any]).flatMap(HarnessAgentProgress.init(object:)),
      canUnpause: f.bool("can_unpause") ?? false, dismissed: f.string("dismissed"),
      isStarred: f.bool("starred") ?? false,
      home: f.string("home").flatMap { $0.isEmpty ? nil : $0 },
      tier: f.string("tier").flatMap { $0.isEmpty ? nil : $0 },
      account: UntrustedText.display(f.string("account")),
      limit: (object["limit"] as? [String: Any]).map { limit in
        let l = HarnessMessage.Fields(limit)
        return LimitStatus(
          kind: LimitKind(wire: l.string("kind")),
          resetsAt: l.int("resets_at").map { Date(timeIntervalSince1970: TimeInterval($0)) },
          topup: l.bool("topup") ?? false, emergency: l.bool("emergency") ?? false,
          account: UntrustedText.display(l.string("account")))
      },
      stayAwake: f.bool("stay_awake") ?? false,
      canStayAwake: f.bool("can_stay_awake") ?? false,
      standing: f.bool("standing") ?? false,
      package: f.string("package").flatMap { $0.isEmpty ? nil : $0 },
      lost: f.bool("lost") ?? false, copy: f.bool("copy") ?? false,
      clash: f.bool("clash") ?? false,
      about: f.string("about").flatMap { $0.isEmpty ? nil : $0 },
      paceHold: f.string("held").flatMap { $0.isEmpty ? nil : PaceHold(wire: $0) },
      stop: AgentStop.from(object),
      startsWith: HarnessStartsWith.from(object), emergency: f.bool("emergency") ?? false,
      emergencyProvider: UntrustedText.display(f.string("emergency_provider")),
      placed: HarnessPlacedNote.from(object), tool: f.bool("tool") ?? false,
      openCall: Self.openCall(from: object["open_call"]),
      status: AgentStatus.from(object),
      providerDisplayName: UntrustedText.display(
        f.string("provider_display_name"), max: UntrustedText.displayNameMax),
      model: UntrustedText.display(f.string("model"), max: UntrustedText.modelMax),
      roleName: f.string("role"))
  }

  /// How long since MICA's last line, in seconds, as of `now`; nil without `outputAt`. Never
  /// negative (a clock a little behind the harness's reads as zero).
  public func secondsSinceOutput(now: Date = Date()) -> TimeInterval? {
    outputAt.map { max(0, now.timeIntervalSince($0)) }
  }

  /// An agent waiting on the human: for an answer or an approval.
  public var needsAttention: Bool { state == "waiting" || state == "approval" }

  /// The notice on the agent's row (lost, copy, name clash), or nil when it has none.
  public var packageNotice: AgentPackageNotice? {
    AgentPackageNotice(lost: lost, copy: copy, clash: clash)
  }

  /// The attached file's path from the microspace root: the package's folder and `about`;
  /// nil when detached or with no package.
  public var attachedFilePath: String? {
    guard let about, let package else { return nil }
    guard let folder = WorkdirTree.packageFolder(of: package) else { return about }
    return folder + "/" + about
  }

  /// The node of the agent's one row: its package's folder, whatever it is doing and
  /// wherever it works (`WorkdirTree.place`); nil for the microspace root.
  public var row: String? {
    WorkdirTree.place(package: package)
  }
}

/// An agent's open approval gate, as its summary carries it: what the phone needs to approve
/// or reject it (`decide`'s `ask`) and to say what it is.
public struct HarnessPendingApproval: Equatable, Hashable, Sendable {
  /// The command the agent asks to run, as the `approve` event's `command` words it.
  public var command: String
  /// The gate's ask id (the `approve` event's `ask`), which `decide` answers by.
  public var ask: String
  /// What the gate offers instead of yes and no (the cold-resume gate's Send, Compact first,
  /// Cancel), with the one to highlight; nil for a plain approval, which keeps approve and
  /// deny. Answered with `HarnessClient.decide(session:ask:choice:)`.
  public var choices: ApprovalChoices?

  public init(command: String, ask: String, choices: ApprovalChoices? = nil) {
    self.command = command
    self.ask = ask
    self.choices = choices
  }

  /// The gate in a decoded JSON object; nil unless it has a string `command` and a non-empty
  /// string `ask`, so a half-formed one reads as absent. `choices` (`{id,label}` objects) and
  /// `default` are absent from a plain approval, and from an older harness's.
  init?(object: [String: Any]) {
    let f = HarnessMessage.Fields(object)
    guard let command = f.string("command"), let ask = f.string("ask"), !ask.isEmpty else {
      return nil
    }
    self.init(
      command: command, ask: ask,
      choices: ApprovalChoices.decode(choices: object["choices"], default: f.string("default")))
  }
}

/// An agent's own progress, as its summary carries it (`progress`): `done` of `total` steps
/// with a short `label`, set by the agent's `set-progress` and drawn as a still bar beside its
/// name. `total` is absent for a step the agent can't count (a label only, no bar).
public struct HarnessAgentProgress: Equatable, Hashable, Sendable {
  /// Steps finished.
  public var done: Int
  /// The steps in all; nil for a label only.
  public var total: Int?
  /// What is being counted (`tests`); empty when none.
  public var label: String
  /// When the agent last set it; nil when absent or not a date-time (never stale then).
  public var at: Date?

  /// How old `at` may get before the bar is drawn dimmed: 30 minutes.
  public static let staleAfter: TimeInterval = 1800

  public init(done: Int, total: Int? = nil, label: String = "", at: Date? = nil) {
    self.done = done
    self.total = total
    self.label = label
    self.at = at
  }

  /// The progress in a decoded JSON object; nil without an integer `done`. A `total` or
  /// `label` of the wrong type reads as absent.
  init?(object: [String: Any]) {
    let f = HarnessMessage.Fields(object)
    guard let done = f.int("done") else { return nil }
    self.init(
      done: done, total: f.int("total"), label: f.string("label") ?? "",
      at: f.string("at").flatMap(HarnessDateTime.date(from:)))
  }

  /// How much of the bar is full, 0 to 1; nil without a `total` of at least 1 (no bar).
  public var fraction: Double? {
    guard let total, total >= 1 else { return nil }
    return min(1, max(0, Double(done) / Double(total)))
  }

  /// The words: `3 of 7 · tests`, `3 of 7` with no label, the label alone with no total
  /// (`tests`), and `done` words for neither.
  public var text: String {
    guard let total else { return label.isEmpty ? "\(done) done" : label }
    return label.isEmpty ? "\(done) of \(total)" : "\(done) of \(total) · \(label)"
  }

  /// `text` as VoiceOver should read it (`3 of 7, tests`: a comma, not a `·` it may say as
  /// "dot"), for `AgentProgressBar`'s `text`.
  public var spoken: String { text.replacingOccurrences(of: " · ", with: ", ") }

  /// The count for a tight place: `3/7`; empty without a `total`.
  public var short: String { total.map { "\(done)/\($0)" } ?? "" }

  /// The agent hasn't set it for `staleAfter` or more, as of `now`; never for a nil `at`.
  public func isStale(now: Date = Date()) -> Bool {
    guard let at else { return false }
    return now.timeIntervalSince(at) >= Self.staleAfter
  }

  /// "not updated for 30 minutes": what a tooltip or a screen reader adds to a stale bar,
  /// which is drawn fainter.
  public static var staleWords: String { "not updated for \(Int(staleAfter / 60)) minutes" }

  /// `staleWords` when the progress is stale as of `now`; nil while it is fresh.
  public func staleWordsWhenStale(now: Date = Date()) -> String? {
    isStale(now: now) ? Self.staleWords : nil
  }
}

/// A wire date-time, as the harness writes one: ISO 8601 with an offset (`Z` or `+11:00`),
/// with or without fractional seconds, and with a `T` or a space between date and time.
enum HarnessDateTime {
  // Built once: a formatter is costly, and this runs on every `list` and `session-updated`.
  // `ISO8601DateFormatter` is thread-safe to use once configured.
  nonisolated(unsafe) private static let plain: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    return formatter
  }()
  nonisolated(unsafe) private static let fractional: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
  }()

  static func date(from text: String) -> Date? {
    var text = text
    let space = text.index(text.startIndex, offsetBy: 10, limitedBy: text.endIndex)
    if let space, space < text.endIndex, text[space] == " " {
      text.replaceSubrange(space...space, with: "T")
    }
    return plain.date(from: text) ?? fractional.date(from: text)
  }
}

/// One of a folder session's shells, as its summary lists it (fx-microprotocol's
/// `shell::ShellInfo`): `1` to `4`, sandboxed, and `!`, the unsandboxed one.
public struct HarnessShell: Equatable, Hashable, Sendable, Identifiable {
  /// `1`, `2`, `3`, `4` or `!`.
  public var name: String
  /// False for `!`, the shell outside the sandbox.
  public var sandboxed: Bool
  /// A command runs (others may wait behind it).
  public var busy: Bool
  /// The shell's running command (or its background one); with none, the oldest queued
  /// one, then the oldest ended one still waiting for `shell-wait`. Nil while the shell is
  /// idle, and from a harness older than fx-microprotocol 6.1.0.
  public var command: HarnessShellCommand?
  /// How many more commands wait behind `command`; 0 when none.
  public var queued: Int
  /// How many ended agent commands wait for `shell-wait`, besides `command`; 0 when none.
  public var uncollected: Int
  /// The name the agent gave the shell (fx-microprotocol 6.4.0): a slug such as `cargo-build`.
  /// Nil while the shell is unnamed, for `!` (never labelled), and from an older harness. `name`
  /// stays the id every shell frame uses; show `displayName`.
  public var label: String?
  /// The shell's worker id (fx-microprotocol 6.13.0): the id `output-ticks` names when
  /// the shell wrote output. Nil from an older harness, and while the shell has none.
  public var worker: String?
  /// The shell's Level 3 state (`status`); nil from an older maha. `workerStatus` falls back.
  public var status: WorkerStatus?

  /// The shell's state: maha's `status`, else Running when `busy`, else Idle.
  public var workerStatus: WorkerStatus { status ?? WorkerStatus(shellBusy: busy) }

  public var id: String { name }

  /// What a front end shows for the shell: its label, else its number (`1`, `!`).
  public var displayName: String { label ?? name }

  public init(
    name: String, sandboxed: Bool = true, busy: Bool = false,
    command: HarnessShellCommand? = nil, queued: Int = 0, uncollected: Int = 0,
    label: String? = nil, worker: String? = nil, status: WorkerStatus? = nil
  ) {
    self.status = status
    self.label = label
    self.worker = worker
    self.name = name
    self.sandboxed = sandboxed
    self.busy = busy
    self.command = command
    self.queued = queued
    self.uncollected = uncollected
  }

  /// The shell in a decoded JSON object; nil without a name. The fields since
  /// fx-microprotocol 6.1.0 are read apart, so a bad one costs only itself: a `command`
  /// that isn't one reads as none, a count that isn't a non-negative integer as 0, a `label`
  /// that isn't a non-empty string as none.
  init?(object: [String: Any]) {
    let f = HarnessMessage.Fields(object)
    guard let name = f.string("name"), !name.isEmpty, let sandboxed = f.bool("sandboxed"),
      let busy = f.bool("busy")
    else { return nil }
    self.init(
      name: name, sandboxed: sandboxed, busy: busy,
      command: (object["command"] as? [String: Any]).flatMap(HarnessShellCommand.init(object:)),
      queued: max(f.int("queued") ?? 0, 0), uncollected: max(f.int("uncollected") ?? 0, 0),
      label: f.string("label").flatMap { $0.isEmpty ? nil : $0 },
      worker: f.string("worker").flatMap { $0.isEmpty ? nil : $0 },
      status: WorkerStatus.from(object))
  }

  /// This shell's part of the agent row's badge (fx-microprotocol's
  /// `ShellInfo::background_count`): `command` when it is a background one (running past
  /// its timeout, or ended and not yet collected), plus `uncollected`.
  public var backgroundCount: Int {
    (command?.state.isBackground == true ? 1 : 0) + uncollected
  }

  /// Whether a Stop (`ShellInput.stop`) can be offered: the summary carries a `command`
  /// that runs, so the harness is one that takes `shell-stop`, and there is something to
  /// stop. A queued command isn't touched by Stop, nor an ended one.
  public var canStop: Bool {
    guard let state = command?.state else { return false }
    return state == .running || state == .background
  }

  /// The unsandboxed shell's name.
  public static let unsandboxedName = "!"
  /// The first shell's, which can't be closed.
  public static let firstName = "1"
  /// How many sandboxed shells a session may have open (`shell::MAX_SANDBOXED`).
  public static let maxSandboxed = 4
}

/// Where a shell's command is (fx-microprotocol 6.1.0, `docs/shells.md`, "The summary's
/// `command`": `CommandState`). An open enum: a state this build doesn't know reads as
/// `running`, as the protocol says a front end shows it.
public enum HarnessShellCommandState: String, Equatable, Hashable, Sendable, CaseIterable {
  /// Waiting its turn behind another command in the shell.
  case queued
  /// Runs, and an agent's call waits on it, or it is a human's line.
  case running
  /// Runs, and the agent's call was answered `running` and moved on.
  case background
  /// Ended with status 0, not yet collected by the agent.
  case finished
  /// Ended with a status other than 0 and 130, not yet collected.
  case failed
  /// Ended with 130 (a ^C: the agent's, a key, or `shell-stop`), not yet collected.
  case stopped

  /// The state a wire name gives; `running` for one this build doesn't know.
  public init(wire: String?) {
    self = wire.flatMap(Self.init(rawValue:)) ?? .running
  }

  /// The wire name.
  public var wire: String { rawValue }

  /// The command has ended (`finished`, `failed` or `stopped`).
  public var hasEnded: Bool { self == .finished || self == .failed || self == .stopped }

  /// The state counts as a background task (`CommandState::is_background`): `background`,
  /// or ended and not yet collected. A `queued` one counts once it starts running.
  public var isBackground: Bool { self == .background || hasEnded }
}

/// A shell's running or waiting command, as its summary lists it (fx-microprotocol 6.1.0's
/// `shell::ShellCommandInfo`).
public struct HarnessShellCommand: Equatable, Hashable, Sendable, Identifiable {
  /// The command's id in its shell: the one `ShellInput.stop` names.
  public var id: String
  /// The command's first line, cut to 120 characters.
  public var text: String
  /// `agent`, `human` or `human-shared`; a newer origin reads as it came.
  public var origin: String
  public var state: HarnessShellCommandState
  /// When it started; for a queued command, when it was queued.
  public var started: Date?
  /// When it ended; only once it has.
  public var ended: Date?
  /// Its exit status; only once it has ended (130 after a ^C).
  public var status: Int?
  /// When a sleeping command wakes (fx-microprotocol 8.15.0); present only while the shell's
  /// `status` is `sleeping` and the command gave a length.
  public var wakes: Date?

  public init(
    id: String, text: String = "", origin: String = "agent",
    state: HarnessShellCommandState = .running, started: Date? = nil, ended: Date? = nil,
    status: Int? = nil, wakes: Date? = nil
  ) {
    self.wakes = wakes
    self.id = id
    self.text = text
    self.origin = origin
    self.state = state
    self.started = started
    self.ended = ended
    self.status = status
  }

  /// The command in a decoded JSON object; nil without an `id`.
  init?(object: [String: Any]) {
    let f = HarnessMessage.Fields(object)
    guard let id = f.string("id"), !id.isEmpty else { return nil }
    self.init(
      id: id, text: f.string("text") ?? "", origin: f.string("origin") ?? "agent",
      state: HarnessShellCommandState(wire: f.string("state")),
      started: f.string("started").flatMap(HarnessDateTime.date(from:)),
      ended: f.string("ended").flatMap(HarnessDateTime.date(from:)), status: f.int("status"),
      wakes: f.string("wakes").flatMap(HarnessDateTime.date(from:)))
  }

  /// A `$` or `$$` line, the user's own.
  public var isHuman: Bool { origin != "agent" }

  /// How long it has run as of `now`, or ran, once ended; never negative; nil without a
  /// `started`, and for a queued command (its `started` is when it was queued, so the
  /// figure would be the wait, not a run).
  public func elapsed(now: Date = Date()) -> TimeInterval? {
    guard let started, state != .queued else { return nil }
    return max((ended ?? now).timeIntervalSince(started), 0)
  }
}

extension HarnessSessionSummary {
  /// The agent row's badge: how many background commands the session's shells hold (a
  /// `background` one, an ended one not yet collected, and `uncollected`); 0 for none, and
  /// for a session with no `shells` or from a harness older than fx-microprotocol 6.1.0.
  public var backgroundCommandCount: Int {
    (shells ?? []).reduce(0) { $0 + $1.backgroundCount }
  }
}

/// One line on an agent session's on-idle queue (fx-macroharness 0.8.1): the harness
/// submits it at the session's next `prompt`, as if a watcher had typed it.
public struct HarnessQueuedLine: Equatable, Hashable, Sendable, Identifiable {
  /// The entry's id, unique within its session (`q1`, `q2`, ...).
  public var id: String
  /// Who queued it: `mail` (mail prompting), or `watcher` (a client's `queue`,
  /// fx-macroharness 0.9.0; any watcher may take it back).
  public var source: String
  /// The id of the client that queued a watcher's entry, as `hello`'s `client` gives each
  /// client its own; nil for mail's.
  public var client: Int?
  /// The line it submits.
  public var text: String

  public init(id: String, source: String, client: Int? = nil, text: String) {
    self.id = id
    self.source = source
    self.client = client
    self.text = text
  }

  /// A watcher's entry, which `unqueue` can take back; mail's can't be.
  public var isWithdrawable: Bool { source == "watcher" }

  /// The entry in a decoded JSON object; nil without an id, a source or a text.
  init?(object: [String: Any]) {
    let f = HarnessMessage.Fields(object)
    guard let id = f.string("id"), let source = f.string("source"), let text = f.string("text")
    else { return nil }
    self.init(id: id, source: source, client: f.int("client"), text: text)
  }
}

/// Why mail waits for an agent the harness can't prompt (`mail-waiting`'s `reason`,
/// fx-macroharness 0.8.0).
public enum HarnessMailReason: Equatable, Hashable, Sendable {
  /// The conversation's lock is held by a MICA the harness doesn't run.
  case heldElsewhere
  /// A watcher stopped the conversation's session: started for again only when a
  /// watcher runs it.
  case stopped
  /// Starting an agent session for it failed.
  case noAgent
  /// A reason from a newer harness.
  case other(String)

  public init(wire: String) {
    self =
      switch wire {
      case "held-elsewhere": .heldElsewhere
      case "stopped": .stopped
      case "no-agent": .noAgent
      default: .other(wire)
      }
  }
}

/// One microspace in the macrospace, from the `microspaces` reply (or an anonymous
/// harness's `microspaces-changed`).
public struct HarnessMicrospace: Equatable, Hashable, Sendable, Identifiable {
  /// As a session's location: relative to the macrospace root, `.` for the root itself;
  /// in an anonymous harness, the folder's canonical absolute path.
  public var location: String
  /// Its folder's name.
  public var name: String
  /// An anonymous harness's plain folder: no `.microspace/` (fx-macroharness 0.14.0).
  public var plain: Bool
  /// Its microbox's mail recipient, a conversation's stamp, from the mover's latest
  /// report (fx-macroharness 1.4.0); nil with no microbox or no recipient. Match a conversation by stamp (`MailRecipientMark`, MacsSharedCore).
  public var recipient: String?
  /// Whether the user nominated that recipient (Make Mail Recipient) rather than it
  /// following him; nil when there's no `recipient`.
  public var nominated: Bool?
  /// A scratch microspace (fx-macroharness 1.92.0, mitp `docs/scratch.md`): one in the
  /// scratch macrospace, its `location` an absolute path; listed last.
  public var scratch: Bool
  /// A scratch row's title: its newest named conversation's name; nil until one has a
  /// name (show `name`).
  public var title: String?

  public var id: String { location }

  /// What a row shows: a scratch row's `title` when it has one, else the folder's name.
  public var displayName: String { title.flatMap { $0.isEmpty ? nil : $0 } ?? name }

  /// The mail address `make-microspace` gives a folder named `name` when it's given none
  /// (fx-macroharness 1.6.0): the name lowercased, ASCII letters and digits only (`Code
  /// Base` gives `codebase`). Empty when none are left: then one must be given.
  public static func defaultAddress(forFolderNamed name: String) -> String {
    String(name.lowercased().unicodeScalars.filter(isAddressCharacter).map(Character.init))
  }

  /// An address `make-microspace` takes as it is, once lowercased: ASCII letters and
  /// digits only, at least one.
  public static func isAddress(_ text: String) -> Bool {
    let lowered = text.lowercased()
    return !lowered.isEmpty && lowered.unicodeScalars.allSatisfy(isAddressCharacter)
  }

  private static func isAddressCharacter(_ scalar: Unicode.Scalar) -> Bool {
    ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar)
  }

  public init(
    location: String, name: String, plain: Bool = false, recipient: String? = nil,
    nominated: Bool? = nil, scratch: Bool = false, title: String? = nil
  ) {
    self.location = location
    self.name = name
    self.plain = plain
    self.recipient = recipient
    self.nominated = nominated
    self.scratch = scratch
    self.title = title
  }
}

/// One subfolder, as `folders` lists it (fx-macroharness 1.7.0, "Browsing for a folder"):
/// a folder to browse into, or to make a microspace of when `eligible`.
public struct HarnessFolder: Equatable, Hashable, Sendable, Identifiable {
  /// Its name.
  public var name: String
  /// Relative to the macrospace root: the next `list-folders`'s or `make-microspace`'s.
  public var location: String
  /// `make-microspace` would take it, by the same checks, but for the address (which
  /// the make settles). An ineligible folder may still hold eligible ones: browse into
  /// any; only inside a microspace is everything ineligible.
  public var eligible: Bool
  /// Why not, when not eligible: `make-microspace`'s refusal, for a human; nil when
  /// eligible.
  public var reason: String?

  public var id: String { location }

  public init(name: String, location: String, eligible: Bool, reason: String? = nil) {
    self.name = name
    self.location = location
    self.eligible = eligible
    self.reason = reason
  }
}

extension AgentStop {
  /// The stop in a wire object's `stop` field (a summary's, or a listed conversation's); nil
  /// when the field is absent or not an object. A state this build doesn't know is kept by
  /// `State(wire:)`; a missing `by` reads as empty.
  static func from(_ object: [String: Any]) -> AgentStop? {
    guard let stop = object["stop"] as? [String: Any] else { return nil }
    let s = HarnessMessage.Fields(stop)
    return AgentStop(
      state: AgentStop.State(wire: s.string("state") ?? ""),
      by: UntrustedText.display(s.string("by")) ?? "",
      at: s.string("at").flatMap(HarnessDateTime.date(from:)))
  }
}
