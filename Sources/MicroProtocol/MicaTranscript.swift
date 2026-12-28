import Foundation
import MacsSharedCore
import Observation

/// What a protocol session shows, and the state of its conversation with MICA: the
/// entries so far, the gate MICA is blocked on (if any), and what the protocol said about
/// activity, conversation, context and provider. Pure state — the pane feeds it MICA's
/// outputs and sends what it returns, the view draws it — so it is tested without a
/// process or a window.
@MainActor
@Observable
public final class MicaTranscript {
  public struct Entry: Identifiable, Equatable, Sendable {
    public let id: Int
    public internal(set) var content: Content
    /// When the row happened, for a front end's hover: a replayed row's is its record entry's
    /// `at`; a live row's is its entry's `at` when it came from one, else when it arrived
    /// here. A front end reads one thing for both. The replay's end line has the time the
    /// replay finished, when the conversation was resumed. Nil for a row with no time of its
    /// own (the "earlier entries not shown" note, a replayed row whose `at` isn't a date-time).
    public internal(set) var at: Date?
    /// For a tool row, where the call ran (fx-microprotocol 7.16.0): false on the host, true in
    /// the sandbox; a live call's is its `tool-banner`'s, a replayed one's its `tool_call`
    /// entry's. Nil when MICA said nothing (an older MICA or record) and on any other row.
    /// Beside `at`, not in `Content.tool`, so a front end's `.tool(` pattern is unchanged.
    public internal(set) var sandboxed: Bool?

    init(id: Int, content: Content, at: Date? = nil, sandboxed: Bool? = nil) {
      self.id = id
      self.content = content
      self.at = at
      self.sandboxed = sandboxed
    }
  }

  public enum Content: Equatable, Hashable, Sendable {
    /// What the human sent at a prompt or as a reply.
    case submission(String)
    /// A line the harness queued itself (`origin` on a `user` entry, fx-microprotocol
    /// 1.109.0): drawn as the harness's, not as the human's typing. `origin` is `mail`
    /// (`MicaOrigin.mail`) for its nudge to check macromail, or a value this build doesn't
    /// know.
    case harnessLine(String, origin: String)
    /// The editor context the submission above carried (`TurnContext.shown`): the
    /// chip's words, `EditorViews.swift · lines 42–48`.
    case editorContext(String)
    /// The human's answer to an approval: its label ("Approved", "Denied: not yet").
    case decision(String)
    case answer(String)
    /// A status line; `severity` as MICA stated it, nil when it didn't (a replayed
    /// notice, an `info` line, an older MICA): the view then guesses from the text.
    case notice(String, MicaVoice, MicaSeverity? = nil)
    /// A tool call and the activity-log lines that followed it. `arguments` is the
    /// model's own arguments object, when MICA sent it (a live `tool-banner` since
    /// protocol 2's later additions, and every replayed call): the Mac's expander
    /// shows it in full. Nil from an older MICA, or a banner outside a model's call.
    case tool(
      name: String, args: String, attention: MicaAttention, log: [String],
      arguments: [String: MicaJSONValue]? = nil)
    /// A line that MICA completes in place ("Compacting... " then "done.").
    case progress(String, done: String?)
    /// A `$` or `$$` line: its output so far, and its exit code once it ends.
    case shell(command: String, shared: Bool, output: String, code: Int?)
    /// Stdout text that isn't protocol: startup lines from a MICA without M1, dotfiles.
    case stray(String)
    /// A stderr line.
    case diagnostic(String)
    /// MACS speaking for itself: the process ended, a feature this MICA lacks.
    case status(String)
    /// A divider between MICA's replayed history and the live transcript: the past is
    /// above the line, everything after arrived fresh.
    case historyEnd
    /// The session switched conversations (protocol 2's `conversation-divider`): `id` is
    /// the new one's short ID, as MICA sent it; `fresh` when it was just made. Nothing
    /// of it replays — the past below the line belongs to the old conversation.
    case conversationDivider(id: String, fresh: Bool)
    /// A finished turn's token cost and speed, from its `usage` events: drawn under the
    /// turn when the prompt returns. Live only: MICA's replay carries no usage.
    case turnUsage(TurnUsage)
    /// Text a program or a file produced, for the human to read as it is (item 084235,
    /// `show` on a call's result): a card under the call's row, headed `label` (`Output of
    /// <command>`, or the file's path), never the model's words. Live and replayed alike.
    case shown(label: String, ShownText)
  }

  /// The gate MICA is blocked on, until MACS answers it.
  public enum Gate: Equatable, Sendable {
    case prompt
    case approve(command: String, detail: String)
    case reply(request: String)
    /// MICA asking who runs a `$`/`$$` line; answered at once, never shown. `cwd` is
    /// where to run it, in `Workdir`'s form.
    case shell(command: String, shared: Bool, cwd: String)
  }

  public private(set) var entries: [Entry] = [] {
    // Any change drops the lookup index; the next lookup rebuilds it in one pass.
    didSet { entryIndex = nil }
  }

  /// Entry id to position, and the latest tool row's id, built together in one pass over
  /// `entries` and dropped by any change to it (so append, insert, remove, clear, replace and
  /// trim are all covered). A network report changes no entry, so it keeps the index.
  private struct EntryIndex {
    var position: [Int: Int]
    var latestToolID: Int?
  }
  @ObservationIgnored private var entryIndex: EntryIndex?

  private func index() -> EntryIndex {
    if let entryIndex { return entryIndex }
    var position: [Int: Int] = [:]
    position.reserveCapacity(entries.count)
    var latest: Int?
    for (at, entry) in entries.enumerated() {
      position[entry.id] = at
      if case .tool = entry.content { latest = entry.id }
    }
    let built = EntryIndex(position: position, latestToolID: latest)
    entryIndex = built
    return built
  }

  /// The id of the latest tool row; nil with none.
  public var latestToolEntryID: Int? { index().latestToolID }

  /// Whether the call whose tool row is entry `id` is running, and how it ended, without
  /// copying the entry or its output; nil when `id` is not a tool row.
  public func callState(forEntry id: Int) -> (running: Bool, ok: Bool?)? {
    guard let at = index().position[id], entries[at].id == id,
      case .tool = entries[at].content
    else { return nil }
    return runningAndOK(id)
  }

  /// The one home of "is this call running": no result yet, and its row is one MICA opened.
  private func runningAndOK(_ id: Int) -> (running: Bool, ok: Bool?) {
    let result = callResults[id]
    return (result == nil && (toolRows.values.contains(id) || openToolID == id), result?.ok)
  }
  public private(set) var gate: Gate?
  /// When the oldest open tool call began, by `streamClock` (seconds); nil when none is open
  /// (item 140832). Kept from the banners and results themselves, not from the rows, which are
  /// trimmed when capped. A front end gives it to `WorkingCogLook`'s helper, so a short call
  /// never shows.
  public private(set) var toolStartedAt: Double?
  @ObservationIgnored private var heldAsk: String?
  /// The open `approve` gate's `read_pass_host`; nil on any other gate and when not offered.
  private var heldReadPassHost: String?
  /// The open `approve` gate's `five_minutes`; nil on any other gate and from an older harness.
  private var heldFiveMinutes: Bool?
  /// The approval `decide` closed, until the harness answers (110915): a refusal puts it back
  /// (`refused`), `gateResolved` or a newer gate drops it.
  private var keptApproval: KeptApproval?

  private struct KeptApproval {
    var command: String
    var detail: String
    var ask: String?
    var readPassHost: String?
    var fiveMinutes: Bool?
    var choices: MicaChoices?
    /// The decision row `decide` drew, and the answer as sent.
    var rowID: Int
    var sent: String
  }
  /// The open `approve` gate's `choices`; nil on any other gate and for a plain approval.
  private var heldChoices: MicaChoices?
  /// The usage limit stopping the agent, from the last `limit` event (fx-microprotocol 6.6.0);
  /// nil while not limited, before any event, and after the bare event. State, like
  /// `workingDirectory`: a conversation's `clear()` keeps it, the next event replaces it.
  public private(set) var limit: MicaLimit?
  /// The last `title` activity. The protocol sends only `idle` and `working`; see
  /// `activity` for what the session is doing.
  public private(set) var titleActivity: MicaActivity?
  public private(set) var conversationID: String?
  /// The conversation's working directory, in `Workdir`'s form, from the last
  /// `cwd-changed`; nil until one arrives.
  public private(set) var workingDirectory: String?
  /// The agent's home directory, from the last `cwd-changed` that carried one (every one
  /// does, from a MICA that knows it); nil until then, and for good from an older MICA.
  public private(set) var homeDirectory: String?
  public private(set) var contextPercent: Int?
  /// `contextPercent` is the micro harness's estimate of the starting context (`estimate`,
  /// 175631), not a real call's figure: set by every `prompt` and every `context-status` that
  /// carries a `percent`, so the first real figure clears it. The over-maximum warning waits
  /// for a real figure.
  public private(set) var contextIsEstimate = false
  /// When the prompt cache expires, from the last `prompt` (`cache_expires_at`,
  /// fx-microprotocol 1.92.0): each prompt sets it, as it sets `contextPercent`; nil when
  /// the provider states no lifetime, or from an older MICA.
  public private(set) var cacheExpiresAt: Date?
  /// The input size of the agent's last request, from `prompt` or `context-status` (`tokens`,
  /// 075218); the last value kept when a message has none. Nil before any figure came.
  public private(set) var contextTokens: Int?
  /// The recommended maximum context per call (`max_tokens`): the micro harness's setting, 0
  /// when its warning is off. Kept like `contextTokens`.
  public private(set) var contextMaxTokens: Int?
  /// The last call's context is over the recommended maximum: both figures seen, the maximum
  /// on, and `tokens` above it (exactly at it is not over). Advice, never a cap.
  public var contextOverMax: Bool {
    guard !contextIsEstimate, let contextTokens, let contextMaxTokens, contextMaxTokens > 0
    else { return false }
    return contextTokens > contextMaxTokens
  }
  public private(set) var provider: String?
  /// The model tier the agent runs, from the last `provider-changed` (nil when that named
  /// none: an agent that pins no tier, or an older MICA).
  public private(set) var tier: String?
  /// The Claude account the agent runs on, from the last `provider-changed` (nil when that
  /// left it out: not a named account, or an older MICA). Untrusted text, already cleaned.
  public private(set) var account: String?
  /// The agent runs on the emergency provider now, from the last `provider-changed` (false
  /// when that left it out, and before any).
  public private(set) var emergency = false
  /// The emergency provider the agent's microspace names, from the last `provider-changed`
  /// (nil when none is set: the switch isn't offered). Untrusted text, already cleaned.
  public private(set) var emergencyProvider: String?
  /// The provider's name as a person reads it, from the last `provider-changed` (nil when
  /// that left it out, or from an older MICA). Untrusted text, already cleaned.
  public private(set) var providerDisplayName: String?
  /// The model's whole id, from the last `provider-changed` (nil when left out): a reader
  /// shows its last `/` segment. Untrusted text, already cleaned.
  public private(set) var model: String?
  /// From `hello`, MICA's first line: its build. Nil until it arrives — and for good
  /// from a MICA too old to speak the protocol.
  public private(set) var micaVersion: String?
  /// The account's usage limits as this session last reported them (`usage-limits`),
  /// the newest kept; nil until it does (an API-key provider never does).
  public private(set) var usageLimits: MicaUsageLimits?
  /// The account's extra usage as this session last reported it (`usage-spend`), the newest
  /// by `fetchedAt` kept; nil until it does.
  public private(set) var usageSpend: UsageSpend?
  /// Whether the provider in use reports account usage figures, from `provider-changed`
  /// (fx-microprotocol 1.109.0): true for a subscription, false for an API key (the
  /// gauge says "none from this provider"), nil when the core doesn't say ("no figures
  /// yet").
  public private(set) var providerReportsUsageLimits: Bool?
  /// From `hello`: the additions this MICA has (`MicaFeature`). Empty until it arrives.
  /// Nothing checks them: every MICA since 1.70 has both, so the transcript behaves as
  /// if they're there (it never echoes a message itself, and asks for earlier entries).
  public private(set) var features: Set<String> = []
  /// From `hello`'s `ui` (`docs/slash-arguments.md`): the slash commands and their first
  /// arguments, for a client that owns the prompt. Nil until a hello that has it arrives.
  public private(set) var helloUI: MicaHelloUI?
  /// How many entries of the current segment come before the oldest one shown, as the
  /// last replay said (`history-done`'s `omitted`): what "show earlier" can still fetch.
  /// 0 when the transcript has the segment's start, or when no replayed row is left to ask
  /// before. A front trim (the `maxEntries` cap, `trimEarlier`) cuts at a record boundary and
  /// adds the records it dropped, so a `replay-more` brings them back with no gap.
  public private(set) var earlierOmitted = 0
  /// A `replay-more` is on its way: no second one until it lands.
  public private(set) var isLoadingEarlier = false
  /// Text a refused submission hands back to the composer (another watcher answered
  /// the gate first): the composer puts it back in its field. A fresh value each time.
  public private(set) var returnedText: ReturnedText?

  public struct ReturnedText: Equatable, Sendable {
    public let id: Int
    public let text: String
  }
  /// Between `started()` and the `exited` output.
  public private(set) var isRunning = false
  /// A file session's agent is asleep (fx-macroharness's "File sessions": the
  /// session's `agent` is `asleep`): no MICA runs, the transcript shows the
  /// conversation's history as read from its files, and the first message sent wakes
  /// it. False for every other session.
  public private(set) var isAsleep = false
  /// A message has woken the agent and MICA hasn't replayed the conversation yet: its
  /// start replay replaces the history read while asleep.
  @ObservationIgnored private var wakeClears = false
  /// The oldest entries go once there are more than this, as scrollback does. 300
  /// (was 1000, before that 5000 — the user keeps asking for zippier tab switches and
  /// he's right each time): the view builds every row eagerly (LazyVStack is the
  /// blank-rows bug, v1.20), so the cap IS the render cost. Want more history than
  /// this? Lazy loading is the proper fix, not a bigger cap.
  public var maxEntries = 300

  /// Bumped when the human has turned to this transcript (a sidebar click) and its
  /// field should take the keyboard: `TranscriptView` watches it. A counter, so the
  /// view reacts even when it already thought the field was focused.
  public private(set) var focusRequest = 0

  /// Messages parked while MICA works (the user: "queue up things for the AI to do once
  /// it's finished its turn"). Ordered; the head sends when the prompt gate returns
  /// (one per returned prompt — MICA works each in turn). The transcript holds the
  /// queue so it survives a tab switch like the draft and history do; the pane
  /// enqueues and drains. The composer recalls the head to the field (✕), which
  /// removes it — so a recalled message is never also filed into history (filing
  /// happens at drain, not enqueue).
  public private(set) var queuedMessages: [String] = []

  /// The events MICA has sent this turn, as one count: the working arc's fuel. The
  /// view re-energises on each move, restarting the 5 s decay — anything at all
  /// means work (an exited event ends the turn and the row with it, so it's exempt).
  /// It moves at most once every `pulseRedrawInterval`, and once more at the end of a
  /// burst, so a run of events never goes unseen.
  public private(set) var thinkingPulse = 0

  /// The spinner's decay state, and the reason it lives here: the transcript survives
  /// a tab switch, the view does not. `dotTimes` are when the newest thinking pulses
  /// arrived (only the two most recent are kept — the physics folds the rest into
  /// `banked`); a rebuilt `WorkingRow` reads these and renders the arc exactly as it
  /// stood, instead of reseeding it at full speed (the user: a stopped spinner must stay
  /// stopped when he returns to the tab; a spinning one keeps its true speed).
  public private(set) var dotTimes: [Double] = []
  public private(set) var banked = 0.0

  /// The pane's view was embedded in the window (a selection, a switch back).
  public func requestFocus() { focusRequest += 1 }

  @ObservationIgnored private var nextID = 0
  /// The plain lines sent at the prompt whose rows were drawn at once (item 153645) and that the
  /// harness has not echoed yet, oldest first: the row's id and the line's trimmed text.
  @ObservationIgnored private var sentLines: [(id: Int, text: String)] = []
  /// Rows of lines sent in an earlier session or conversation that were never echoed.
  @ObservationIgnored private var abandonedLines: [Int] = []
  /// The composer's sends to a busy agent's queue, oldest first, shown as "sending" chips from
  /// Enter until the first summary after the harness's `queued` reply (175624). Beside
  /// `sentLines`, but a send ends at the summary, not at the echo.
  public private(set) var queuedSends: [QueuedSend] = []
  @ObservationIgnored private var nextQueuedSendID = 1
  /// The tool row this turn's latest `tool-banner` opened, for its `tool-result`; by id,
  /// since rows past `maxEntries` drop off the front. Nil between turns.
  @ObservationIgnored private var openToolID: Int?
  /// The tool row each call id names (`tool-banner`'s `call`, or a replayed call's
  /// `call_id`, which is the same id), until its result.
  @ObservationIgnored private var toolRows: [String: Int] = [:]
  /// When each open call (by `call` id) began, for `toolStartedAt`.
  @ObservationIgnored private var openCallStarts: [String: Double] = [:]
  /// When an open call with no `call` id (an older MICA's) began; it belongs to the turn's
  /// latest banner, and its result clears it.
  @ObservationIgnored private var calllessStart: Double?
  /// The replay's calls still open, by id: their rows' indices in `pendingReplay`.
  @ObservationIgnored private var pendingCalls: [String: Int] = [:]
  /// What the replay keeps beside its rows (compactions, network reports, every call's
  /// row), by their indices in `pendingReplay`.
  @ObservationIgnored private var pendingExtras = MicaReplay.Extras()

  /// The compactions shown, by their rows' entry ids: each row is a `.notice` of
  /// `CompactionSummary.text`, which a view that knows this table draws as one
  /// collapsed row expanding to the summary (12 Nov), and any other as a quiet notice.
  /// Kept beside `Content`, not in it, so a client switching over `Content` (FXIsoscope)
  /// builds unchanged.
  public private(set) var compactions: [Int: CompactionSummary] = [:]

  /// The compaction whose row is entry `id`, if it is one.
  public func compaction(forEntry id: Int) -> CompactionSummary? { compactions[id] }

  /// Each tool call's network reports (MICA's `net` field), by its tool row's entry id:
  /// attached by the report's `call`, never by position (with the claude core a call's
  /// reports come before its banner), and drawn on the row instead of as notices
  /// (12 Nov). A report with no `call`, or from an older MICA, is a notice as before.
  public private(set) var network: [Int: CallNetwork] = [:]

  /// The network reports of the call whose tool row is entry `id`.
  public func network(forEntry id: Int) -> CallNetwork? { network[id] }

  /// Every call's tool row, by call id, for its network reports: kept after its result,
  /// since a call's last reports can arrive just after it.
  @ObservationIgnored private var netRows: [String: Int] = [:]
  /// Live reports whose call has no row yet, waiting for its banner; any still waiting
  /// at the prompt or an exit draw as the notices they were.
  @ObservationIgnored private var pendingNet: [MicaReplay.PendingReport] = []

  /// The running calls' output so far (`tool-output`), by their tool rows' entry ids:
  /// for display only, and only while a row is expanded (the user, 12 Nov). A call's goes
  /// at its result, and every one at the prompt or an exit.
  public private(set) var liveOutput: [Int: ToolOutputTail] = [:]

  /// The output of the call whose tool row is entry `id`, while it runs.
  public func liveOutput(forEntry id: Int) -> ToolOutputTail? { liveOutput[id] }

  /// How each ended call went, by its tool row's entry id: the live `tool-result`, or a
  /// replayed `tool_result` entry. A call with no result is absent.
  public private(set) var callResults: [Int: CallResult] = [:]

  /// The call whose tool row is entry `id`, in full; nil when `id` is not a tool row.
  /// A call with no result yet is running while its turn is on and its row is one MICA
  /// opened (its banner came, or a replayed call may still be open).
  public func callDetail(forEntry id: Int) -> CallDetail? {
    guard let at = index().position[id], entries[at].id == id,
      case .tool(let name, let args, _, _, let arguments) = entries[at].content
    else { return nil }
    let result = callResults[id]
    let state = runningAndOK(id)
    return CallDetail(
      entryID: id, name: name, args: args, arguments: arguments, running: state.running,
      ok: state.ok, summary: result?.summary ?? "",
      output: result?.output ?? liveOutput[id].map { $0.shownLines.map(\.text).joined(separator: "\n") } ?? "", outputBytes: result?.outputBytes)
  }

  /// The latest tool row's call, for a "details of the last call" action; nil with none.
  public var latestCall: CallDetail? {
    latestToolEntryID.flatMap { callDetail(forEntry: $0) }
  }

  /// The replay's rows so far, held until `history-done` so its "N earlier entries not
  /// shown" draws above the tail it belongs to; any other output draws them first, so
  /// a replay that never ends still shows.
  @ObservationIgnored private var pendingReplay: [Content] = []
  @ObservationIgnored private var replaying = false
  /// The bracketed replay under way (`history-begin`), nil for an unbracketed one (an
  /// older MICA's start).
  @ObservationIgnored private var pendingReason: MicaReplayReason?
  /// The lowest `seq` among the replay's entries so far.
  @ObservationIgnored private var pendingOldestSeq: Int?
  /// The conversation (stamp) the last replay was for: a `replay-more` names it, so a
  /// switch in between makes MICA skip it.
  @ObservationIgnored private var replayedConversation = ""
  /// The `seq` of the oldest replayed entry shown, which a `replay-more` asks before.
  @ObservationIgnored private var oldestSeq: Int?
  /// The "N earlier entries not shown" row, replaced when older entries are prepended:
  /// where the view offers to show them.
  public private(set) var omittedNoteID: Int?
  /// Rows prepended by `more` replays, on top of `maxEntries`: the cap trims from the
  /// front, so without this the rows just fetched would be the first to go.
  @ObservationIgnored private var prependedRows = 0
  /// The record `seq` of each replayed row, by entry id (a row with no entry of its own has
  /// its predecessor's): where a front trim may cut, and what `oldestSeq` becomes after it.
  /// Live rows, the notes and the replay's end line have none.
  @ObservationIgnored private var rowSeq: [Int: Int] = [:]
  /// A replay's rows are being drawn: a trim during it leaves the omitted note for its end.
  @ObservationIgnored private var drawingReplay = false
  /// A trim during the replay changed what the omitted note says.
  @ObservationIgnored private var noteStale = false

  /// The reply streaming in (`answer-delta`, v1.30.31): its text so far, as drawn, while
  /// a run of deltas is open; nil otherwise. The run's `answer` replaces it with the
  /// finished entry; a run the turn leaves open (an interrupted or failed reply) is
  /// dropped, never recorded. Redrawn at most every `streamRedrawInterval`.
  public private(set) var streamingText: String?
  /// What the model has sent back this turn (thinking, reply, tool lines), as drawn; nil
  /// before the turn's first piece. It stays after the turn, with state `done` or `ended`,
  /// until the next turn's first piece replaces it. Redrawn at most every
  /// `streamRedrawInterval`; live only, never recorded.
  public private(set) var modelOutput: ModelOutput?
  /// The whole of it so far, ahead of what's drawn.
  @ObservationIgnored private var modelWork: ModelOutput?
  @ObservationIgnored private var modelDrawnAt = -Double.infinity
  @ObservationIgnored private var modelFlushBooked = false
  @ObservationIgnored private var modelRun = 0
  /// The open round's reply came as deltas, so its `answer` adds nothing.
  @ObservationIgnored private var modelReplyStreamed = false
  /// The open run's speed in tokens a second, estimated from the deltas' arrival (a
  /// token taken as `charactersPerToken` characters); nil until it can be measured.
  /// The turn's stats line keeps the core's own numbers.
  public private(set) var streamingRate: Double?
  /// How often at most the streaming text redraws: the deltas come far faster, and a redraw
  /// lays the whole text out again (the user, 21 Nov: no need for more than a few a second).
  public static let streamRedrawInterval = 0.2
  /// How often at most the working arc is told of an event (`thinkingPulse`): the thinking
  /// dots and banners come far faster than an arc needs. The decay state still records
  /// every one, at its true time; only the observers' wake-ups are spaced.
  public static let pulseRedrawInterval = 0.15
  /// The estimate's characters to a token: the usual rule of thumb for English.
  public static let charactersPerToken = 4.0
  /// The rate needs this long a run before it means anything.
  static let streamRateMinimumSpan = 0.25
  /// The open run's whole text so far, ahead of what's drawn.
  @ObservationIgnored private var streamBuffer = ""
  /// When the open run's first delta and its latest arrived; nil with no run open.
  @ObservationIgnored private var streamStartedAt: Double?
  @ObservationIgnored private var streamLastAt = 0.0
  @ObservationIgnored private var streamDrawnAt = -Double.infinity
  /// A redraw is booked for the open run's buffered deltas.
  @ObservationIgnored private var streamFlushBooked = false
  /// When `thinkingPulse` last moved, and whether a trailing move is booked for it.
  @ObservationIgnored private var pulseBumpedAt = -Double.infinity
  @ObservationIgnored private var pulseBooked = false
  /// Bumped when a booked move is cancelled, so the closure booked for it does nothing.
  @ObservationIgnored private var pulseRun = 0
  /// Bumped when a run closes, so a redraw booked for it does nothing.
  @ObservationIgnored private var streamRun = 0
  /// The streaming clock, in seconds; a stand-in in tests.
  @ObservationIgnored public var streamClock: () -> Double = {
    Date.now.timeIntervalSinceReferenceDate
  }
  /// Runs a redraw `delay` seconds on.
  public typealias StreamFlushBooking = (Double, @escaping @MainActor () -> Void) -> Void
  /// Books the coalesced redraw; tests run it by hand.
  @ObservationIgnored public var bookStreamFlush: StreamFlushBooking = { delay, flush in
    Task { @MainActor in
      try? await Task.sleep(for: .seconds(delay))
      flush()
    }
  }

  /// This turn's `usage` so far; drawn and cleared when the prompt returns.
  @ObservationIgnored private var turnUsage: TurnUsage?
  /// The `at` of this turn's last live entry: when its usage line says it ended.
  @ObservationIgnored private var turnLastAt: String?
  /// The time of the live entry being drawn, for the rows it draws; nil outside one.
  @ObservationIgnored private var liveAt: Date?
  /// The clock for a turn whose entries carried no `at`; a stand-in in tests.
  @ObservationIgnored public var now: () -> Date = { Date() }

  public init(conversationID: String? = nil) {
    self.conversationID = conversationID
  }

  /// Work is under way, MICA's or a `$` line's: MICA is starting up or mid-turn, or
  /// blocked on the `$`/`$$` line MACS is running for its `shell` gate. Stop applies.
  public var isWorking: Bool {
    guard isRunning, !isAsleep else { return false }
    return switch gate {
    case nil, .shell: true
    case .prompt, .approve, .reply: false
    }
  }

  /// What the session is doing. The open gate says it for approvals and questions —
  /// the protocol leaves those out of `title` — and for a `$` line MACS is running
  /// (MICA sends no `working` title before that gate); the last title says the rest.
  public var activity: MicaActivity? {
    switch gate {
    case .approve: .approval
    case .reply: .question
    case .shell: .working
    case .prompt, nil: titleActivity
    }
  }

  /// What a bare `$` or `$$` shows: MICA's own usage line, word for word, now that the
  /// client that runs the line shows it.
  public static let shellUsage =
    "[usage: $command runs it in zsh; $$command also adds it and its output to the conversation]"

  /// Closes the open `shell` gate with the line MACS ran for it: the reply for MICA
  /// (`output` as it came, ANSI codes and all; `code` 130 when interrupted), with where
  /// its shell finished (`cwd` inside the microspace, `cwdOutside` outside it; neither
  /// when not known). Nil when no `shell` gate is open.
  public func answerShell(
    output: String, code: Int, cwd: String? = nil, cwdOutside: String? = nil
  ) -> MicaInput? {
    guard case .shell(let command, _, _) = gate else { return nil }
    gate = nil
    return .shell(command: command, output: output, code: code, cwd: cwd, cwdOutside: cwdOutside)
  }

  /// The protocol version this code speaks. A `hello` with a higher one is a breaking
  /// change: the transcript says so, and decodes what it can.
  public static let protocolVersion = 2

  /// Records a thinking pulse's arrival into the decay state: the turn's first pulse
  /// seeds a dot (the arc starts at full speed — v1.22.10's outcome, now model-side);
  /// every pulse after folds and appends, exactly as the view's onChange did. Called
  /// from `apply` on the main actor — the same moment the view used to stamp. The
  /// time is a parameter so tests can build real multi-second dot histories.
  public func noteSpinnerPulse(at now: Double) {
    let folded = SpinnerPhysics.folded(dots: dotTimes, banked: banked)
    dotTimes = dotTimes.isEmpty ? [now] : folded.dots + [now]
    banked = folded.banked
  }

  private func noteSpinnerPulse() { noteSpinnerPulse(at: Date.now.timeIntervalSinceReferenceDate) }

  // MARK: A file session's agent

  /// The file's agent is asleep (again): nothing runs, no gate is open, and the first
  /// message sent wakes it (`submit` returns it as a line, which the harness keeps for
  /// MICA's first prompt). What is shown stays: the history read from the
  /// conversation's files, or the transcript of the run that just ended.
  public func asleep() {
    isAsleep = true
    gate = nil
    titleActivity = nil
    dotTimes = []
    banked = 0
    isLoadingEarlier = false
    endStream()
    finishModel(.ended)
    endCalls()
  }

  /// The file's agent is awake: MICA runs, and its own prompt opens the gate.
  public func awake() {
    guard isAsleep else { return }
    isAsleep = false
    if !isRunning { isRunning = true }
  }

  // MARK: MICA → MACS

  /// A fresh process: clears the old session's gate and activity, leaving the entries
  /// alone (a restart's pane reset has already cleared them, and a resumed MICA replays
  /// the conversation itself). The spinner state clears with the gate: the new
  /// session's first pulse seeds a fresh arc.
  public func started() {
    abandonSentLines()
    isRunning = true
    gate = nil
    titleActivity = nil
    micaVersion = nil
    features = []
    helloUI = nil
    dotTimes = []
    banked = 0
    pendingReplay = []
    replaying = false
    pendingReason = nil
    pendingOldestSeq = nil
    isLoadingEarlier = false
    turnUsage = nil
    turnLastAt = nil
    endStream()
    endCalls()
  }

  /// Applies one output from the session.
  public func apply(_ output: MicaOutput) {
    switch output {
    case .message(.history), .message(.historyDone): break
    default: endReplay(omitted: 0)
    }
    // Any event arriving mid-turn is evidence of work: it restarts the working arc's
    // decay (the 5 s counter) — thinking dots, tool banners, activity lines, progress,
    // shell traffic alike. Inside the switch the value-binding cases (toolBanner(…)
    // etc.) would shadow a bare bump case for exactly the events that matter most:
    // first match wins, and the v1.22.11 bump sat unreachable behind them (the user's
    // still spinner under run-shell). One stamp before the dispatch can't be shadowed.
    if case .exited = output {
      // The turn is over: the decay state dies with it, so the next turn's first
      // pulse seeds a fresh arc (a session's spinner state never outlives its turn).
      dotTimes = []
      banked = 0
      cancelPulseBooking()
    } else if case .message(.answerDelta) = output {
      // Deltas come many a second: they pulse the arc as they're drawn (`drawStream`),
      // not each one, so each doesn't cost a redraw.
    } else if case .message(.thinkingDelta) = output {
      // Thinking deltas never pulse the arc: they come many a second, and the model
      // output's own redraw is spaced by `streamRedrawInterval`.
    } else {
      bumpPulse()
      noteSpinnerPulse()
    }
    switch output {
    case .message(let message): apply(message)
    case .stray(let text):
      if !text.trimmingCharacters(in: .whitespaces).isEmpty { append(.stray(text)) }
    case .diagnostic(let text):
      if !text.trimmingCharacters(in: .whitespaces).isEmpty { append(.diagnostic(text)) }
    case .exited(let code):
      endStream()
      finishModel(.ended)
      endCalls()
      flushPendingNet()
      isRunning = false
      gate = nil
      titleActivity = nil
      turnUsage = nil
      turnLastAt = nil
      append(
        .status(
          code.map { $0 == 0 ? "MICA ended." : "MICA ended (exit code \($0))." }
            ?? "MICA was stopped."))
    }
  }

  /// The line the harness sends with an `open-file-viewer` ("Opened a viewer: docs/a.svg"), as
  /// a notice content. The transcript draws no row for the event itself: the harness's
  /// notice is the line, and one that has viewers reads the path back with
  /// `viewerPath(ofNotice:)` to reveal the viewer when it's clicked.
  public nonisolated static func viewerNotice(path: String) -> Content {
    .notice(viewerNoticePrefix + path, .harness, .info)
  }

  /// The file a `viewerNotice` names (relative to the microspace root); nil for any
  /// other notice.
  public nonisolated static func viewerPath(ofNotice content: Content) -> String? {
    guard case .notice(let text, .harness, _) = content, text.hasPrefix(viewerNoticePrefix)
    else { return nil }
    let path = String(text.dropFirst(viewerNoticePrefix.count))
    return path.isEmpty ? nil : path
  }

  private nonisolated static let viewerNoticePrefix = "Opened a viewer: "

  /// The line the harness sends with an `open-file-editor` ("Opened an editor: docs/x.md"), as
  /// `viewerNotice` for a viewer: clicked, it reveals the editor.
  public nonisolated static func editorNotice(path: String) -> Content {
    .notice(editorNoticePrefix + path, .harness, .info)
  }

  /// The file an `editorNotice` names; nil for any other notice.
  public nonisolated static func editorPath(ofNotice content: Content) -> String? {
    guard case .notice(let text, .harness, _) = content, text.hasPrefix(editorNoticePrefix)
    else { return nil }
    let path = String(text.dropFirst(editorNoticePrefix.count))
    return path.isEmpty ? nil : path
  }

  private nonisolated static let editorNoticePrefix = "Opened an editor: "

  /// The row for a note in a `user` entry's context (`TurnContext.notes`: `[resumed: …]`,
  /// `[restart: …]`): what the harness told the agent, a small harness row under the message.
  /// A harness notice, so both apps already draw it.
  public nonisolated static func noteRow(_ note: String) -> Content {
    .notice(note, .harness, .info)
  }

  private func apply(_ message: MicaMessage) {
    switch message {
    case .hello(let protocolVersion, let version, let features, let ui):
      micaVersion = version
      self.features = Set(features)
      helloUI = ui
      if protocolVersion > Self.protocolVersion {
        append(
          .status(
            "MICA \(version) speaks protocol version \(protocolVersion); this FXMacroscope "
              + "knows version \(Self.protocolVersion). Some of the session may not show: "
              + "update FXMacroscope."))
      }
    case .answer(let text):
      // It closes the open run, if any, and its text is the run's: it replaces it.
      endStream()
      if !modelReplyStreamed { noteModel(.reply, text, .answering) }
      modelReplyStreamed = false
      append(.answer(text))
    case .answerDelta(let text):
      modelReplyStreamed = true
      streamDelta(text)
      noteModel(.reply, text, .answering)
    case .thinkingDelta(let text): noteModel(.thinking, text, .thinking)
    case .thinkingDot:
      noteModel(.thinking, "", .thinking)
    case .notice(let text, let voice, _, _, let severity, let net?) where net.call != nil:
      attach(net, call: net.call!, notice: .notice(text, voice, severity))
    case .notice(let text, _, _, _, _, _) where RateLimitNotice.isRoutine(text):
      // The usage gauge shows it.
      break
    case .notice(let text, _, _, _, _, _) where CompactionSummary.isNotice(text):
      // Live, MICA sends no compaction entry, only this: the row is the notice's, its
      // figures and no summary.
      if let row = CompactionSummary(notice: text) {
        append(.notice(row.text, .harness))
        if let id = entries.last?.id { compactions[id] = row }
      }
    case .notice(let text, let voice, _, _, let severity, _): append(.notice(text, voice, severity))
    case .toolBanner(let name, let args, let attention, _, let arguments, let call, let sandboxed):
      noteModel(.tool, name, .waitingOnTool)
      noteCallOpened(call)
      append(.tool(name: name, args: args, attention: attention, log: [], arguments: arguments))
      if let sandboxed, !entries.isEmpty { entries[entries.count - 1].sandboxed = sandboxed }
      openToolID = entries.last?.id
      if let call, let id = openToolID {
        toolRows[call] = id
        netRows[call] = id
        for waiting in pendingNet where waiting.call == call {
          network[id, default: CallNetwork()].add(waiting.report)
        }
        pendingNet.removeAll { $0.call == call }
        if let run = pendingShellCalls.removeValue(forKey: call) { attach(run, toRow: id) }
      }
    case .toolOutput(let call, let stream, let text, let dropped, let tail):
      // For a call with a row; any other is ignored, as the spec says.
      guard let id = toolRows[call] else { break }
      var output = tail ? ToolOutputTail() : liveOutput[id] ?? ToolOutputTail()
      output.append(text, stream: stream, dropped: dropped)
      liveOutput[id] = output
    case .toolResult(let tool, let ok, let summary, let call, let output, let outputBytes, let show):
      // One result per call, right after it ends (a gate, a question or activity events
      // may come between). With a `call`, it's that call's row; without, calls run one
      // at a time, so it belongs to the turn's latest banner. Its live output gives way
      // to it. Noted as the replay notes it: a failure always, a success's summary
      // (what the call did) unless a runner's.
      noteCallClosed(call)
      let resultID = call.flatMap { toolRows.removeValue(forKey: $0) } ?? openToolID
      if let resultID, liveOutput[resultID] != nil { liveOutput[resultID] = nil }
      if let resultID {
        callResults[resultID] = CallResult(
          ok: ok, summary: summary, output: output, outputBytes: outputBytes)
      }
      // The card of what the human is to read as it is, under the call's row.
      if let show {
        let callArguments: [String: MicaJSONValue]? =
          resultID.flatMap { id in entries.last(where: { $0.id == id }) }.flatMap {
            if case .tool(_, _, _, _, let arguments) = $0.content { arguments } else { nil }
          }
        append(.shown(label: ShownText.label(arguments: callArguments), show))
      }
      guard let note = MicaReplay.resultNote(tool: tool, ok: ok, text: summary),
        let id = resultID, let index = entries.lastIndex(where: { $0.id == id }),
        case .tool(let name, let args, let attention, let log, let arguments) = entries[index].content
      else { break }
      entries[index].content = .tool(
        name: name, args: args, attention: attention, log: log + [note], arguments: arguments)
    case .activityEvent(_, _, let net?) where net.call != nil:
      // Its notice twin carries the report to the call's row.
      break
    case .activityEvent(let text, let narration, _):
      // The log line belongs to the tool call it follows; one with no call before it
      // is the log's alone. A marked narration only repeats the banner, so it is
      // dropped here; an older MICA marks none, and `ToolFormat.expandedLog`'s
      // prefix list catches those.
      if !narration, let last = entries.indices.last,
        case .tool(let name, let args, let attention, let log, let arguments) = entries[last].content
      {
        entries[last].content = .tool(
          name: name, args: args, attention: attention, log: log + [text], arguments: arguments)
      }
    case .progress(let text): append(.progress(text, done: nil))
    case .progressDone(let text, _):
      if let index = entries.lastIndex(where: {
        if case .progress(_, nil) = $0.content { true } else { false }
      }), case .progress(let opening, _) = entries[index].content {
        entries[index].content = .progress(opening, done: text)
      } else {
        append(.notice(text, .harness))
      }
    case .title(let new): titleActivity = new
    case .conversationChanged(let id, _): conversationID = id
    case .cwdChanged(let cwd, let home):
      workingDirectory = cwd
      if let home { homeDirectory = home }
    case .openFile, .openFileEditor:
      // no row: the harness sends its own notice ("Opened a viewer: <path>") with the
      // event, and that is the transcript's line (a replay has it too)
      break
    case .shellStarted(let command, let shared):
      append(.shell(command: command, shared: shared, output: "", code: nil))
    case .shellOutput(let text):
      updateOpenShell { command, shared, output, _ in
        .shell(command: command, shared: shared, output: output + ANSI.stripped(text), code: nil)
      }
    case .shellDone(_, let code):
      updateOpenShell { command, shared, output, _ in
        .shell(command: command, shared: shared, output: output, code: code)
      }
    case .prompt(
      let percent, let provider, let conversation, let cacheExpiresAt, let tokens, let maxTokens,
      let estimate):
      // A run still open at the prompt was interrupted or failed: no `answer` will
      // come, and its text was never the conversation's. It goes.
      endStream()
      // a reply run still open means the turn was cut short
      finishModel(modelReplyStreamed ? .ended : .done)
      gate = .prompt
      openToolID = nil  // the turn is over: a stray result can't reach back into it
      endCalls()
      flushPendingNet()
      if var turnUsage {
        turnUsage.endedAt = turnLastAt.flatMap(TurnUsage.date(fromRecordTime:)) ?? now()
        append(.turnUsage(turnUsage), at: turnUsage.endedAt)
      }
      turnUsage = nil
      turnLastAt = nil
      contextPercent = percent
      contextIsEstimate = estimate
      if let tokens { contextTokens = tokens }
      if let maxTokens { contextMaxTokens = maxTokens }
      self.cacheExpiresAt = cacheExpiresAt
      self.provider = provider.isEmpty ? self.provider : provider
      if !conversation.isEmpty { conversationID = conversation }
    case .approve(let command, let detail, let ask, let readPassHost, let choices, let fiveMinutes):
      gate = .approve(command: command, detail: detail)
      heldAsk = ask
      heldReadPassHost = readPassHost
      heldFiveMinutes = fiveMinutes
      heldChoices = choices
      keptApproval = nil
    case .reply(let request, let ask):
      gate = .reply(request: request)
      heldAsk = ask
      heldReadPassHost = nil
      heldFiveMinutes = nil
      heldChoices = nil
      keptApproval = nil
    case .shell(let command, let shared, let cwd):
      // MICA asks who runs the `$`/`$$` line: MACS does. The pane runs it, draws it
      // through the `shell-*` cases above, and closes the gate with `answerShell`.
      gate = .shell(command: command, shared: shared, cwd: cwd)
    case .viewInput, .fileMoved:
      // A file session's (fx-microprotocol 1.94.0): only a harness hosting the file's
      // view acts on them, and none does here yet.
      break
    case .historyBegin(let conversation, let reason, _):
      endStream()
      replaying = true
      pendingReplay = []
      pendingCalls = [:]
      pendingExtras = MicaReplay.Extras()
      pendingReason = reason
      pendingOldestSeq = nil
      replayedConversation = conversation
      // A woken agent's first replay is the conversation itself: it replaces the
      // history read from its files while it slept.
      if wakeClears, reason == .start {
        wakeClears = false
        clear()
      }
      // A switch or a request replaces what is shown: the conversation is the one
      // source of truth, and a switch shows the new one alone, under the divider MICA
      // sent just before it, which names it. A start's replay lands in a pane that is
      // already fresh for this process (a restart resets it), after MICA's startup
      // warnings and the pane's own notes, which a clear would lose.
      if reason.isWhole, reason != .start {
        let heading = entries.last.flatMap {
          if case .conversationDivider = $0.content, reason == .switch { $0.content } else { nil }
        }
        clear()
        if let heading { append(heading) }
      }
    case .history(let entry):
      replaying = true
      pendingOldestSeq = min(pendingOldestSeq ?? entry.seq, entry.seq)
      MicaReplay.draw(entry, into: &pendingReplay, extras: &pendingExtras)
      // A call replayed without its result may still be running: its row is where a
      // late watcher's `tail` goes.
      switch entry.body {
      case .toolCall(let callID, _, _) where !callID.isEmpty:
        pendingCalls[callID] = pendingReplay.count - 1
      case .toolResult(let callID, _, _, _, _, _): pendingCalls[callID] = nil
      default: break
      }
    case .historyDone(let omitted):
      replaying = true
      endReplay(omitted: omitted)
    case .entry(let entry):
      turnLastAt = entry.at
      liveAt = TurnUsage.date(fromRecordTime: entry.at)
      defer { liveAt = nil }
      drawLive(entry)
    case .conversationDivider(let id, let fresh):
      abandonSentLines()
      append(.conversationDivider(id: id, fresh: fresh))
    case .providerChanged(
      let name, let reports, let newTier, let newAccount, let isEmergency, let emergencyName,
      let newDisplayName, let newModel):
      if !name.isEmpty { provider = name }
      if let reports { providerReportsUsageLimits = reports }
      tier = newTier
      account = newAccount
      emergency = isEmergency
      emergencyProvider = emergencyName
      providerDisplayName = newDisplayName
      model = newModel
    case .usage(let usage): turnUsage = (turnUsage ?? TurnUsage()).adding(usage)
    case .contextStatus(let percent, let expires, let tokens, let maxTokens, let estimate):
      if let tokens { contextTokens = tokens }
      if let maxTokens { contextMaxTokens = maxTokens }
      if let percent {
        contextPercent = percent
        contextIsEstimate = estimate
      }
      if let expires { cacheExpiresAt = expires }
    case .usageLimits(let limits): usageLimits = MicaUsageLimits.keeping(limits, over: usageLimits)
    case .usageSpend(let spend): usageSpend = UsageSpend.keeping(spend, over: usageSpend)
    case .limit(let limit): self.limit = limit
    // `approval-declined` isn't drawn (yet).
    case .approvalDeclined: break
    case .blankLine, .unknown: break
    }
  }

  // MARK: What the model sends back, in order

  /// One piece of the turn's model output. The first piece after a finished turn starts a
  /// new one. An empty `text` (a thinking dot) only moves the state.
  private func noteModel(_ kind: ModelOutput.Kind, _ text: String, _ state: ModelOutput.State) {
    let before = modelWork
    var work = modelWork ?? ModelOutput()
    if work.state.isFinished {
      work = ModelOutput()
      modelReplyStreamed = false
    }
    work.state = state
    if !text.isEmpty { work.add(kind, text) }
    modelWork = work
    if work != before { drawModel() }
  }

  /// Draws the work at once when the last draw is `streamRedrawInterval` old, else by one
  /// redraw booked for then.
  private func drawModel() {
    let now = streamClock()
    let wait = modelDrawnAt + Self.streamRedrawInterval - now
    if wait <= 0 {
      modelFlushBooked = false
      modelRun += 1
      modelDrawnAt = now
      if modelOutput != modelWork { modelOutput = modelWork }
    } else if !modelFlushBooked {
      modelFlushBooked = true
      let run = modelRun
      bookStreamFlush(wait) { [weak self] in
        guard let self, self.modelRun == run else { return }
        self.modelFlushBooked = false
        self.modelDrawnAt = self.streamClock()
        if self.modelOutput != self.modelWork { self.modelOutput = self.modelWork }
      }
    }
  }

  /// The turn is over (`prompt`) or the process is (`exited`, asleep): the heading says
  /// so, drawn at once, and the text stays.
  private func finishModel(_ state: ModelOutput.State) {
    guard var work = modelWork, !work.state.isFinished else { return }
    work.state = state
    modelWork = work
    modelRun += 1
    modelFlushBooked = false
    modelDrawnAt = streamClock()
    modelOutput = work
    modelReplyStreamed = false
  }

  /// Forgets it, for a pane reset.
  private func forgetModel() {
    modelRun += 1
    modelFlushBooked = false
    modelDrawnAt = -.infinity
    modelWork = nil
    modelReplyStreamed = false
    if modelOutput != nil { modelOutput = nil }
  }

  // MARK: The reply as it streams

  /// One `answer-delta`: buffered, and drawn at once when the last draw is
  /// `streamRedrawInterval` old, else by a redraw booked for then (one at a time).
  private func streamDelta(_ text: String) {
    let now = streamClock()
    if streamStartedAt == nil { streamStartedAt = now }
    streamLastAt = now
    streamBuffer += text
    let wait = streamDrawnAt + Self.streamRedrawInterval - now
    if wait <= 0 {
      drawStream()
    } else if !streamFlushBooked {
      streamFlushBooked = true
      let run = streamRun
      bookStreamFlush(wait) { [weak self] in
        guard let self, self.streamRun == run else { return }
        self.drawStream()
      }
    }
  }

  /// Moves `thinkingPulse` at once when it last moved `pulseRedrawInterval` ago or more, else
  /// by one move booked for then (one at a time), so a burst of events wakes the arc's
  /// observers twice at most.
  private func bumpPulse() {
    let now = streamClock()
    let wait = pulseBumpedAt + Self.pulseRedrawInterval - now
    if wait <= 0 {
      cancelPulseBooking()
      pulseBumpedAt = now
      thinkingPulse += 1
    } else if !pulseBooked {
      pulseBooked = true
      let run = pulseRun
      bookStreamFlush(wait) { [weak self] in
        guard let self, self.pulseRun == run else { return }
        self.pulseBooked = false
        self.pulseBumpedAt = self.streamClock()
        self.thinkingPulse += 1
      }
    }
  }

  /// Drops a trailing move that is booked: it does nothing when it comes, even if another
  /// has been booked since.
  private func cancelPulseBooking() {
    pulseRun += 1
    pulseBooked = false
  }

  /// Draws the buffered text, and its rate, and pulses the working arc.
  private func drawStream() {
    streamFlushBooked = false
    guard let startedAt = streamStartedAt else { return }
    streamDrawnAt = streamClock()
    streamingText = streamBuffer
    let span = streamLastAt - startedAt
    streamingRate =
      span >= Self.streamRateMinimumSpan
      ? Double(streamBuffer.count) / Self.charactersPerToken / span : nil
    // Already spaced by the redraw interval, which is longer than the pulse's.
    cancelPulseBooking()
    pulseBumpedAt = streamDrawnAt
    thinkingPulse += 1
    noteSpinnerPulse()
  }

  /// The turn or the process is over: no call is running, and none of their output
  /// stays.
  private func endCalls() {
    toolRows = [:]
    openCallStarts = [:]
    calllessStart = nil
    if toolStartedAt != nil { toolStartedAt = nil }
    if !liveOutput.isEmpty { liveOutput = [:] }
  }

  /// A `tool-banner` opened a call: `call` its id, nil from an older MICA.
  private func noteCallOpened(_ call: String?) {
    let now = streamClock()
    if let call {
      if openCallStarts[call] == nil { openCallStarts[call] = now }
    } else if calllessStart == nil {
      calllessStart = now
    }
    refreshToolStartedAt()
  }

  /// A `tool-result` ended a call (one with no `call` ends the call-less one).
  private func noteCallClosed(_ call: String?) {
    if let call { openCallStarts[call] = nil } else { calllessStart = nil }
    refreshToolStartedAt()
  }

  private func refreshToolStartedAt() {
    let oldest = (Array(openCallStarts.values) + [calllessStart].compactMap { $0 }).min()
    if toolStartedAt != oldest { toolStartedAt = oldest }
  }

  /// Closes the open run, drawn or not: its `answer` arrived, or the turn ended.
  private func endStream() {
    streamRun += 1
    streamFlushBooked = false
    streamStartedAt = nil
    streamBuffer = ""
    streamDrawnAt = -.infinity
    if streamingText != nil { streamingText = nil }
    if streamingRate != nil { streamingRate = nil }
  }

  /// Draws the held replay: the omitted note first, then the rows, then the line
  /// between the replayed past and the live future. A `more` replay goes above
  /// everything instead, in place of the old omitted note, with no line of its own. A
  /// no-op outside a replay.
  private func endReplay(omitted: Int) {
    guard replaying else { return }
    replaying = false
    let reason = pendingReason
    pendingReason = nil
    defer {
      pendingReplay = []
      pendingCalls = [:]
      pendingExtras = MicaReplay.Extras()
      pendingOldestSeq = nil
    }
    MicaReplay.finish(&pendingReplay, extras: &pendingExtras)
    if reason == .more {
      isLoadingEarlier = false
      prepend(omitted: omitted)
      return
    }
    omittedNoteID = nil
    // Set before the rows are drawn: the cap's trim, if it bites, moves them.
    oldestSeq = pendingOldestSeq
    earlierOmitted = oldestSeq == nil ? 0 : omitted
    drawingReplay = true
    if omitted > 0 {
      append(.status(MicaReplay.omittedNote(omitted)), at: nil)
      omittedNoteID = entries.last?.id
    }
    let firstRowID = nextID
    for (index, seq) in pendingExtras.rowSeq { rowSeq[firstRowID + index] = seq }
    // The rows go in with one write and no trim of their own: the cap bites once, when the
    // line between past and future is appended below (it counts as a row, as before), and
    // what it drops is pruned then (`pruneKept`), so a long conversation is not trimmed row
    // by row as it is built.
    var replayed: [Entry] = []
    replayed.reserveCapacity(pendingReplay.count)
    for (index, row) in pendingReplay.enumerated() {
      replayed.append(
        Entry(
          id: nextID, content: row, at: replayedAt(index),
          sandboxed: pendingExtras.rowSandboxed[index]))
      nextID += 1
    }
    entries.append(contentsOf: replayed)
    // A replayed call without its result may be running: a `tail` for it goes to its row.
    for (call, index) in pendingCalls { toolRows[call] = firstRowID + index }
    keepExtras { firstRowID + $0 }
    if omitted > 0 || !pendingReplay.isEmpty { append(.historyEnd, at: now()) }
    drawingReplay = false
    if noteStale {
      noteStale = false
      refreshOmittedNote()
    }
  }

  /// A `more` replay's rows, above everything shown: the old omitted note goes, and a
  /// new one heads the rows when entries remain before them.
  private func prepend(omitted: Int) {
    if let id = omittedNoteID, let index = entries.firstIndex(where: { $0.id == id }) {
      entries.remove(at: index)
    }
    omittedNoteID = nil
    var rows: [Entry] = []
    if omitted > 0 {
      rows.append(Entry(id: nextID, content: .status(MicaReplay.omittedNote(omitted))))
      omittedNoteID = nextID
      nextID += 1
    }
    let firstRowID = nextID
    for (index, row) in pendingReplay.enumerated() {
      rows.append(
        Entry(
          id: nextID, content: row, at: replayedAt(index),
          sandboxed: pendingExtras.rowSandboxed[index]))
      nextID += 1
    }
    keepExtras { firstRowID + $0 }
    for (index, seq) in pendingExtras.rowSeq { rowSeq[firstRowID + index] = seq }
    entries.insert(contentsOf: rows, at: 0)
    // The note isn't counted against the cap, as it isn't a row of the conversation.
    prependedRows += pendingReplay.count
    if let seq = pendingOldestSeq { oldestSeq = seq }
    earlierOmitted = oldestSeq == nil ? 0 : omitted
  }

  /// The replay's extras, from row indices to the rows' entry ids (`id(index)`).
  private func keepExtras(_ id: (Int) -> Int) {
    for (index, row) in pendingExtras.compactions { compactions[id(index)] = row }
    for (index, calls) in pendingExtras.network { network[id(index)] = calls }
    for (index, result) in pendingExtras.rowResult { callResults[id(index)] = result }
    for (call, index) in pendingExtras.callRows { netRows[call] = id(index) }
  }

  /// A live report with a call: onto its call's row, or held until the row comes.
  private func attach(_ report: NetReport, call: String, notice: Content) {
    if let id = netRows[call] {
      network[id, default: CallNetwork()].add(report)
    } else {
      pendingNet.append(MicaReplay.PendingReport(call: call, notice: notice, report: report))
    }
  }

  /// The reports whose call never showed a row, drawn where the turn ended, as the
  /// notices they were (collapsed into one line per run, as a replay draws them).
  private func flushPendingNet() {
    guard !pendingNet.isEmpty else { return }
    var rows: [Content] = []
    var extras = MicaReplay.Extras()
    extras.pendingNet = pendingNet
    pendingNet = []
    MicaReplay.finish(&rows, extras: &extras)
    for row in rows { append(row) }
  }

  /// An entry MICA filed and sent live (`entry`). A submission draws as one; a `$$`
  /// run draws as its shell row unless this transcript ran it (the row is already
  /// there, its exit code in). Other kinds have live events of their own.
  private func drawLive(_ entry: MicaRecordEntry) {
    switch entry.body {
    case .user(let text):
      let shown = TurnContext.shown(message: text, context: entry.context)
      // the row drawn when the line was sent stands for this entry: what follows it (the chip,
      // the harness's notes) goes right after that row, above anything drawn since
      var after: Int?
      if !shown.text.isEmpty {
        if entry.origin == nil, let row = claimSentLine(shown.text) {
          after = row
        } else {
          // a line from another window, or the harness's: a new turn starts
          forgetModel()
          append(
            entry.origin.map { .harnessLine(shown.text, origin: $0) } ?? .submission(shown.text))
        }
      }
      // what the harness told the agent (`[resumed: …]`, `[restart: …]`), as its own row
      let extras = (shown.chip.map { [Content.editorContext($0)] } ?? []) + shown.notes.map(Self.noteRow)
      for extra in extras {
        if let row = after, let index = entries.firstIndex(where: { $0.id == row }) {
          entries.insert(Entry(id: nextID, content: extra, at: liveAt ?? now()), at: index + 1)
          nextID += 1
          after = nextID - 1
        } else {
          append(extra)
        }
      }
    case .shell(let command, let output, let code, let shared):
      let ran = entries.last(where: {
        if case .shell = $0.content { true } else { false }
      })
      if case .shell(command, shared, _, .some) = ran?.content { return }
      append(.shell(command: command, shared: shared, output: output, code: code))
    default: break
    }
  }

  /// Whether the entry's `text` is the oldest sent line still waiting for its echo, and its row
  /// is still there: that line is then no longer pending.
  private func claimSentLine(_ text: String) -> Int? {
    pruneSentLines()
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let at = sentLines.firstIndex(where: { $0.text == trimmed }) else { return nil }
    return sentLines.remove(at: at).id
  }

  /// Drops the sent lines whose rows are gone (trimmed away, or cleared).
  private func pruneSentLines() {
    sentLines.removeAll { sent in !entries.contains { $0.id == sent.id } }
  }

  /// A new session or conversation: what is still pending was never echoed and now can't be
  /// claimed by a later echo of the same text; its row stays listed as pending.
  private func abandonSentLines() {
    pruneSentLines()
    abandonedLines.append(contentsOf: sentLines.map(\.id))
    sentLines = []
  }

  private func updateOpenShell(
    _ change: (String, Bool, String, Int?) -> Content
  ) {
    guard
      let index = entries.lastIndex(where: {
        if case .shell(_, _, _, nil) = $0.content { true } else { false }
      }), case .shell(let command, let shared, let output, let code) = entries[index].content
    else { return }
    entries[index].content = change(command, shared, output, code)
  }

  // MARK: MACS → MICA

  /// Parks `text` for when the prompt gate returns. False when there is nothing to
  /// queue for: MICA already at its prompt (send it now), or the session ended.
  @discardableResult
  public func enqueue(_ text: String) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard isRunning, gate != .prompt, !trimmed.isEmpty else { return false }
    queuedMessages.append(trimmed)
    return true
  }

  /// The head of the queue when the prompt gate is open, removed from it — the
  /// caller sends it through the ordinary path. Filing into the composer's history
  /// happens HERE, at the drain, so a message the human recalled (✕ off the chip)
  /// before its turn never ghosts into ↑/↓. Nil when the queue is empty or MICA
  /// is not at its prompt.
  public func dequeueForPrompt() -> String? {
    guard gate == .prompt, !queuedMessages.isEmpty else { return nil }
    return queuedMessages.removeFirst()
  }

  /// Recalls the head of the queue back to the composer: removed, unsent, unfiled.
  public func recallQueuedHead() -> String? {
    guard !queuedMessages.isEmpty else { return nil }
    return queuedMessages.removeFirst()
  }

  /// Drops every queued message (the session ended: nothing will ever drain).
  public func clearQueue() {
    queuedMessages.removeAll()
  }

  /// Removes an arbitrary queued message (the ✕ on a non-head chip): unsent,
  /// unfiled. Nil when the index is past the queue.
  @discardableResult
  public func removeQueued(at index: Int) -> String? {
    guard queuedMessages.indices.contains(index) else { return nil }
    return queuedMessages.remove(at: index)
  }

  /// Sends `text` at the open prompt or reply gate. Nil when neither is open. MICA
  /// sends a message back as an `entry` (`live-entries`), which draws it; a slash
  /// command files none, so it is still echoed here.
  /// `editorContext` goes with a message for a MICA that reads it (`hello`'s
  /// `editor-context`); never with an empty line, a `/command` or a `$` line.
  ///
  /// `shell` is the shell chosen in a folder session's terminal (fx-microprotocol
  /// 1.95.0): a `$` or `$$` line names it, and runs there; nil, or shell `1`, names none.
  public func submit(
    _ text: String, editorContext: EditorContext? = nil, shell: String? = nil
  ) -> MicaInput? {
    // A file session's agent asleep: a message wakes it, or a `$` line, which keeps its
    // shell (the harness starts MICA and answers its first prompt with the line). An empty line wakes nothing.
    if isAsleep, gate == nil {
      let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return nil }
      isAsleep = false
      wakeClears = true
      forgetModel()
      append(.status("Waking the file's agent…"))
      // A `$` line typed in shell N wakes the agent and still runs in shell N.
      return .line(
        text, editorContext: takesEditorContext(text) ? editorContext : nil,
        shell: Self.lineShell(text, chosen: shell))
    }
    switch gate {
    case .prompt:
      gate = nil
      forgetModel()
      if text.hasPrefix("/") {
        append(.submission(text))
      } else if let plain = Self.plainLine(text) {
        // shown at once; the harness's echo of it (an `entry`) replaces this row
        sentLines.append((id: nextID, text: plain))
        append(.submission(text))
      }
      return .line(
        text, editorContext: takesEditorContext(text) ? editorContext : nil,
        shell: Self.lineShell(text, chosen: shell))
    case .reply:
      gate = nil
      append(.submission(text))
      return .answer(text)
    case .approve, .shell, nil:
      return nil
    }
  }

  /// The text of a plain line (not empty, not a `/` or `$` line), trimmed; nil otherwise.
  static func plainLine(_ text: String) -> String? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty || trimmed.hasPrefix("/") || trimmed.hasPrefix("$") ? nil : trimmed
  }

  /// The rows of plain lines sent and drawn at once that the harness has not echoed yet (item
  /// 153645), oldest first. A row that stays here after its session ended or the line was
  /// refused was never filed: an app may mark it unsent.
  public var pendingSubmissionRows: [Int] {
    (abandonedLines + sentLines.map(\.id)).filter { id in entries.contains { $0.id == id } }
  }

  /// The `line`'s `shell` for `text` with `chosen` the terminal's shell: only a `$` or
  /// `$$` line names one, and never shell `1`, which is the harness's default.
  static func lineShell(_ text: String, chosen: String?) -> String? {
    guard let chosen, chosen != "1", !chosen.isEmpty,
      text.trimmingCharacters(in: .whitespaces).hasPrefix("$")
    else { return nil }
    return chosen
  }

  /// What a line queued for the next prompt carries, by the same rules as `submit` (the
  /// harness hands both to MICA's `line` as they came): the editor context for a message
  /// to a MICA that reads it, never for an empty line, a `/command` or a `$` line; the
  /// shell only a `$` or `$$` line names, never shell `1`.
  public func queuedLineFields(
    _ text: String, editorContext: EditorContext?, shell: String?
  ) -> (editorContext: EditorContext?, shell: String?) {
    (
      takesEditorContext(text) ? editorContext : nil,
      Self.lineShell(text, chosen: shell)
    )
  }

  /// Whether MICA reads an editor context (`hello` named `editor-context`): the
  /// composer shows its editor chip only then.
  public var readsEditorContext: Bool { features.contains(MicaFeature.editorContext) }

  /// A file agent's transcript sets this: every MICA a file session starts reads the editor
  /// context, so a message takes it before `hello` has named the feature (a queued line, or
  /// the line that wakes an asleep agent). False for a folder agent's transcript, which
  /// waits for `hello`.
  public var takesEditorContextBeforeHello = false  // holds after `hello` too: it skips the feature check

  /// Whether MICA takes a `pause` reply at its prompt (`hello` named `pause`): show a
  /// pause control only then.
  public var acceptsPause: Bool { features.contains(MicaFeature.pause) }

  /// Whether MICA takes an `unpause` reply at its prompt (`hello` named `unpause`): show an
  /// Unpause control only then; a running MICA from before keeps it greyed until it restarts.
  public var acceptsUnpause: Bool { features.contains(MicaFeature.unpause) }

  /// The id a harness stamped on the open `approve` or `reply` gate (fx-microprotocol
  /// 1.109.0): opaque, for a watcher to answer by. Nil on any other gate, and when none.
  public var gateAsk: String? {
    switch gate {
    case .approve, .reply: heldAsk
    default: nil
    }
  }

  /// The choices the open `approve` gate offers instead of yes and no, with the default;
  /// answer with `MicaChoice.id` (as `y` is answered). Nil on any other gate and for a plain
  /// approval, which keeps y/N.
  public var gateChoices: MicaChoices? {
    if case .approve = gate { heldChoices } else { nil }
  }

  /// Whether a line sent at the prompt takes the editor context: a message, for a MICA
  /// that reads it.
  func takesEditorContext(_ text: String) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return (readsEditorContext || takesEditorContextBeforeHello) && !trimmed.isEmpty
      && !trimmed.hasPrefix("/")
      && !trimmed.hasPrefix("$")
  }

  /// What the open approval offers beside Approve and Deny: the read pass (`r`) when the
  /// request carried a `read_pass_host`, "Approve for 5 Minutes" when it did not. Nil when
  /// no approval is open.
  public var approvalOffer: ApprovalOffer? {
    guard case .approve = gate else { return nil }
    return ApprovalOffer(readPassHost: heldReadPassHost, fiveMinutes: heldFiveMinutes)
  }

  /// Answers the open approval: `y`, `5`, `r` (only where the request offered the read
  /// pass), or anything else for no, with an optional comment riding along as
  /// `answer: comment`. Nil when no approval is open.
  public func decide(_ answer: String, comment: String = "") -> MicaInput? {
    guard case .approve(let command, let detail) = gate else { return nil }
    let readPassHost = heldReadPassHost
    let fiveMinutes = heldFiveMinutes
    let choices = heldChoices
    gate = nil
    let comment = comment.trimmingCharacters(in: .whitespacesAndNewlines)
    let sent = comment.isEmpty ? answer : "\(answer): \(comment)"
    // `r` approves only where it was offered; elsewhere the harness reads it as a decline.
    let approved = answer == "y" || answer == "5" || (answer == "r" && readPassHost != nil)
    append(
      .decision(
        Self.decisionLabel(
          answer: sent, approved: approved, readPassHost: readPassHost, choices: choices,
          fiveMinutes: ApprovalOffer(readPassHost: readPassHost, fiveMinutes: fiveMinutes)
            .offersFiveMinutes(command: command))))
    if let rowID = entries.last?.id {
      keptApproval = KeptApproval(
        command: command, detail: detail, ask: heldAsk, readPassHost: readPassHost,
        fiveMinutes: fiveMinutes, choices: choices, rowID: rowID, sent: sent)
    }
    return .decision(sent)
  }

  /// The harness took the answer `decide` sent (`taken`, for a decide over the wire): the
  /// kept approval goes. A `5` the harness took as a plain yes (`appliedAsPlainYes`: it
  /// answered `decided` with `approve`) says so in its row, as five minutes were not opened.
  public func decideTaken(appliedAsPlainYes: Bool = false) {
    defer { keptApproval = nil }
    guard appliedAsPlainYes, let kept = keptApproval,
      kept.sent == "5" || kept.sent.hasPrefix("5:"),
      let at = entries.firstIndex(where: { $0.id == kept.rowID })
    else { return }
    let comment = kept.sent.dropFirst(1).drop { $0 == ":" || $0 == " " }
    entries[at].content = .decision(
      comment.isEmpty ? ApprovalOffer.noPassLabel : "\(ApprovalOffer.noPassLabel): \(comment)")
  }

  /// An approval's row label from the answer as sent (`y`, `5`, `r`, `n`, any of them with
  /// `: comment`): "Approved", "Approved for 5 minutes", "Approved reads on HOST" or
  /// "Denied", then the comment. `readPassHost` is the request's, when it offered the read
  /// pass: the host in an `r` row's label, and a `5` there reads plain "Approved", since
  /// five minutes is not offered at that prompt. A replayed row has no host.
  ///
  /// A gate with `choices` (fx-microprotocol 6.6.0) is answered with a choice's id: the row
  /// says that choice's label (`Compact first`), and a plain `y` there says the default's
  /// (what the harness reads `y` as). A replayed row has no choices, so the cold-resume gate's
  /// own ids say their labels (`MicaChoices.coldLabels`); any other answer is as before.
  nonisolated public static func decisionLabel(
    answer: String, approved: Bool, readPassHost: String? = nil, choices: MicaChoices? = nil,
    fiveMinutes: Bool? = nil
  ) -> String {
    let parts = answer.split(separator: ":", maxSplits: 1)
    let head = parts.first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
    let comment = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
    if let choices, let chosen = choices.choice(id: head) ?? (head == "y" ? choices.defaultChoice : nil) {
      return comment.isEmpty ? chosen.label : "\(chosen.label): \(comment)"
    }
    if choices == nil, let label = MicaChoices.coldLabels[head] {
      return comment.isEmpty ? label : "\(label): \(comment)"
    }
    let label =
      !approved ? "Denied"
      : head == ApprovalOffer.readPassAnswer
        ? ApprovalOffer.approvedReadsLabel(readPassHost: readPassHost)
      : head == "5" && readPassHost == nil && fiveMinutes != false
        ? "Approved for 5 minutes" : "Approved"
    return comment.isEmpty ? label : "\(label): \(comment)"
  }

  /// ⌃C: cuts the turn or `$` command short, or withdraws from an open approval or
  /// question (MICA treats an interrupted gate as the end of the turn). Nil at the
  /// prompt, where an interrupt ends the session (protocol v1), and once MICA has gone.
  /// Nil at a `shell` gate too: the `$` line is MACS's to stop, and its answer (code
  /// 130) closes the gate.
  public func interrupt() -> MicaInput? {
    guard isRunning, gate != .prompt else { return nil }
    if case .shell = gate { return nil }
    if gate != nil {
      gate = nil
      append(.status("Interrupted."))
    }
    return .interrupt
  }

  /// What keystrokes typed at a terminal mean here — the phone's Send, Approve and keys
  /// arrive as keystrokes. A line ending in Return answers the open gate; Esc or ⌃C
  /// is `interrupt()`. Anything else means nothing without a terminal.
  public func input(forKeystrokes text: String) -> MicaInput? {
    if text == "\u{1B}" || text == "\u{03}" { return interrupt() }
    guard text.hasSuffix("\r") else { return nil }
    let body = String(text.dropLast())
    if case .approve = gate {
      let answer = body.trimmingCharacters(in: .whitespaces)
      return decide(answer.lowercased() == "y" ? "y" : answer)
    }
    return submit(body)
  }

  /// The text the open gate is about, as MICA words its own notification of it. The
  /// `shell` gate is answered without a human, so it never notifies.
  public var gateNote: String? {
    switch gate {
    case .approve(let command, _): "approve? \(command)"
    case .reply(let request): "question: \(request)"
    case .prompt, .shell, nil: nil
    }
  }

  // MARK: Reading

  /// A status line from the client itself, not from MICA: something it did on its own,
  /// such as relaunching into a new conversation.
  public func note(_ text: String) {
    if !text.isEmpty { append(.status(text)) }
  }

  /// Earlier entries can be asked for: MICA is running, some came before the oldest one
  /// shown, and no request is on its way (every MICA since 1.70 answers `replay-more`).
  public var canLoadEarlier: Bool {
    isRunning && !isAsleep && !isLoadingEarlier && earlierOmitted > 0
  }

  /// The request for the entries before the oldest one shown, when there are any
  /// (`replay-requests`); nil otherwise, or while one is on its way.
  /// `count` nil leaves the number to MICA's `replay-entries`.
  public func requestEarlier(count: Int? = nil) -> MicaInput? {
    guard canLoadEarlier, !replaying, let oldestSeq else { return nil }
    isLoadingEarlier = true
    return .replayMore(
      before: oldestSeq, count: count,
      conversation: replayedConversation.isEmpty ? nil : replayedConversation)
  }

  /// A replay is arriving (the first one, or a request for earlier entries answered): its
  /// rows are held and drawn when it ends. `requestEarlier` gives nil meanwhile.
  public var isReplaying: Bool { replaying }

  /// The entry showing the tool call `callID` (the `call_id` of an audit entry, a banner
  /// and a replayed call), or nil when none shows it: an older MICA whose banners carry no
  /// call id, a call earlier than the entries held (`canLoadEarlier` says whether they
  /// can be fetched), or a call whose row was trimmed. Rows loaded back after a trim put
  /// their calls back, from the replay's `callRows`.
  public func entryID(forCall callID: String) -> Int? {
    netRows[callID]
  }

  /// The harness refused `input` (`message` says why: another watcher answered the gate
  /// first): the transcript says so, and a refused message or reply comes back as
  /// `returnedText`, so it can be sent again.
  ///
  /// A refused approval answer (110915) puts the approval back: the decision row `decide`
  /// drew goes and the gate opens again, so the card comes back. Not when the gate was
  /// answered elsewhere meanwhile (`gateResolved`) or a newer gate replaced it.
  public func refused(_ input: MicaInput, message: String) {
    if case .decision = input, let kept = keptApproval, gate == nil {
      entries.removeAll { $0.id == kept.rowID }
      gate = .approve(command: kept.command, detail: kept.detail)
      heldAsk = kept.ask
      heldReadPassHost = kept.readPassHost
      heldFiveMinutes = kept.fiveMinutes
      heldChoices = kept.choices
    }
    keptApproval = nil
    append(.status("Not sent: \(message)."))
    switch input {
    case .line(let text, _, _), .answer(let text):
      guard !text.isEmpty else { return }
      if case .line = input { dropSentLine(text) }
      returnedText = ReturnedText(id: (returnedText?.id ?? 0) + 1, text: text)
    case .replayMore:
      isLoadingEarlier = false
    default: break
    }
  }

  /// Another watcher answered the open gate (the harness's `gate-resolved`, named by
  /// its request's type): it closes here too. One already closed by this transcript's
  /// own answer is left alone.
  public func gateResolved(_ type: String) {
    let open: String? =
      switch gate {
      case .prompt: "prompt"
      case .approve: "approve"
      case .reply: "reply"
      case .shell: "shell"
      case nil: nil
      }
    if open == type { gate = nil }
    if type == "approve" { keptApproval = nil }
  }

  /// The app moved `input` (a plain line) from the screen to the harness's queue: its row,
  /// drawn when it was sent, goes, so the queue's echo draws a fresh row where it really
  /// happened, after any output that came between. Nothing else changes: a line that isn't
  /// pending, or an input that isn't a line, is left alone.
  public func withdrawSentLine(_ input: MicaInput) {
    guard case .line(let text, _, _) = input else { return }
    dropSentLine(text)
  }

  /// A refused line was not sent: its row, drawn when it was sent, goes (the "Not sent" row says
  /// what happened and the text is back to send again).
  private func dropSentLine(_ text: String) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let at = sentLines.lastIndex(where: { $0.text == trimmed }) else { return }
    let sent = sentLines.remove(at: at)
    entries.removeAll { $0.id == sent.id }
  }

  /// One send to the agent's queue, as its chip shows it (175624).
  public struct QueuedSend: Equatable, Sendable, Identifiable {
    public enum State: Equatable, Sendable {
      /// Waiting for the `queued` reply.
      case sending
      /// No reply after the slow time: still waiting, never failed on time alone.
      case slow
      /// The connection dropped before the reply.
      case notSent
    }

    /// A local id, unique within the transcript.
    public let id: Int
    public let text: String
    /// The queue entry an append send went onto (the last appendable one), if any.
    public let appendTarget: String?
    public let sentAt: Date
    public internal(set) var state: State
    /// The queue entry the `queued` reply named; nil until the reply.
    public internal(set) var queuedID: String?

    /// The reply came, so the next summary drops the chip.
    public var replied: Bool { queuedID != nil }
  }

  /// Records a send at Enter, for the composer to clear its field; returns its id.
  @discardableResult
  public func addQueuedSend(text: String, appendTarget: String? = nil) -> Int {
    let id = nextQueuedSendID
    nextQueuedSendID += 1
    queuedSends.append(
      QueuedSend(
        id: id, text: text, appendTarget: appendTarget, sentAt: now(), state: .sending,
        queuedID: nil))
    return id
  }

  /// Moves a send with no reply after `slowAfter` seconds to `slow`; it keeps waiting.
  public func tickQueuedSends(slowAfter: TimeInterval) {
    let at = now()
    for i in queuedSends.indices where queuedSends[i].state == .sending {
      if at.timeIntervalSince(queuedSends[i].sentAt) >= slowAfter { queuedSends[i].state = .slow }
    }
  }

  /// The `queued` reply: the chip stays until the next summary. A send already `notSent` is
  /// back to normal, since the harness did take it.
  public func queuedSendReplied(_ id: Int, queuedID: String) {
    guard let i = queuedSends.firstIndex(where: { $0.id == id }) else { return }
    queuedSends[i].queuedID = queuedID
    queuedSends[i].state = .sending
  }

  /// A summary arrived: each send whose reply came goes (the summary's own chip, or the agent
  /// having taken the line, replaces it).
  public func queuedSendsSummary() {
    queuedSends.removeAll { $0.replied }
  }

  /// The harness refused a queued send: the chip goes, the transcript says so, and the text
  /// comes back as `returnedText`.
  public func refusedQueuedSend(_ id: Int, message: String) {
    guard let i = queuedSends.firstIndex(where: { $0.id == id }) else { return }
    let send = queuedSends.remove(at: i)
    append(.status("Not sent: \(message)."))
    returnText(send.text)
  }

  /// The connection dropped: every send still waiting for a reply is `notSent`.
  public func queuedSendsConnectionLost() {
    for i in queuedSends.indices where !queuedSends[i].replied { queuedSends[i].state = .notSent }
  }

  /// A click on a `notSent` chip: its text comes back as `returnedText`.
  public func putBackQueuedSend(_ id: Int) {
    guard let i = queuedSends.firstIndex(where: { $0.id == id }),
      queuedSends[i].state == .notSent
    else { return }
    returnText(queuedSends.remove(at: i).text)
  }

  /// After a reconnect, settles each `notSent` send, oldest first. `queueTexts` are the texts
  /// of the new summary's queue entries that a client queued (the app leaves mail's out). A send
  /// goes when:
  /// - a queue entry has its text, or
  /// - this transcript holds the agent's echo of that text since it was sent
  ///
  /// Else its text comes back as `returnedText` if `fieldIsEmpty`; only the first can, and the
  /// rest stay `notSent`, as does one when the field has text. It matches on text, since a
  /// client id can change across a reconnect, and each entry or echo matches one send.
  public func queuedSendsReconnected(queueTexts: [String], fieldIsEmpty: Bool) {
    var entriesLeft = queueTexts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    var echoes: [(text: String, at: Date)] = entries.compactMap { entry in
      guard let at = entry.at else { return nil }
      switch entry.content {
      case .submission(let text), .harnessLine(let text, _):
        return (text.trimmingCharacters(in: .whitespacesAndNewlines), at)
      default: return nil
      }
    }
    var field = fieldIsEmpty
    var kept: [QueuedSend] = []
    for send in queuedSends {
      guard send.state == .notSent else {
        kept.append(send)
        continue
      }
      let text = send.text.trimmingCharacters(in: .whitespacesAndNewlines)
      if let at = entriesLeft.firstIndex(of: text) {
        entriesLeft.remove(at: at)
      } else if let at = echoes.firstIndex(where: { $0.text == text && $0.at >= send.sentAt }) {
        echoes.remove(at: at)
      } else if field {
        returnText(send.text)
        field = false
      } else {
        kept.append(send)
      }
    }
    queuedSends = kept
  }

  private func returnText(_ text: String) {
    returnedText = ReturnedText(id: (returnedText?.id ?? 0) + 1, text: text)
  }

  /// Forgets everything shown, for a pane reset.
  public func clear() {
    entries.removeAll()
    sentLines = []
    queuedSends = []
    abandonedLines = []
    openToolID = nil
    endCalls()
    forgetModel()
    omittedNoteID = nil
    oldestSeq = nil
    earlierOmitted = 0
    isLoadingEarlier = false
    prependedRows = 0
    rowSeq = [:]
    noteStale = false
    compactions = [:]
    network = [:]
    callResults = [:]
    netRows = [:]
    pendingNet = []
    shellRuns = [:]
    shellRows = [:]
    pendingShellCalls = [:]
  }

  // MARK: A folder session's terminal

  /// Each command in the session's terminal, by the entry id of its row: a `$` or `$$`
  /// line's own `.shell` row, or the agent's call's tool row (fx-microprotocol 1.95.0's
  /// `shell-command`). The row leads to the command in the terminal. Kept beside
  /// `Content`, as `network` is, so a client switching over `Content` builds unchanged.
  public private(set) var shellRuns: [Int: ShellRun] = [:]

  /// The command whose row is entry `id`, if it ran in the session's terminal.
  public func shellRun(forEntry id: Int) -> ShellRun? { shellRuns[id] }

  /// The row each command's run has, by `shell` and `id`.
  @ObservationIgnored private var shellRows: [String: Int] = [:]
  /// The agent's commands whose call has no row yet, by call: attached at its banner.
  @ObservationIgnored private var pendingShellCalls: [String: ShellRun] = [:]

  private static func shellKey(_ shell: String, _ id: String) -> String { "\(shell)/\(id)" }

  /// A frame about the session's shells: a command's start gives it a row (a `$` or
  /// `$$` line's, drawn as a `.shell` row whose output is in the terminal) or joins it to
  /// the agent's call's tool row; its end fills in the status and how long it took. The
  /// terminal's bytes and sizes are the terminal's, not the transcript's.
  public func apply(shell event: ShellEvent) {
    switch event {
    case .command(let shell, let id, let command, let origin, let call):
      let run = ShellRun(shell: shell, id: id, command: command, origin: origin, call: call)
      if origin.isHuman {
        append(.shell(command: command, shared: origin == .humanShared, output: "", code: nil))
        if let row = entries.last?.id { attach(run, toRow: row) }
      } else if let call {
        if let row = netRows[call] {
          attach(run, toRow: row)
        } else {
          pendingShellCalls[call] = run
        }
      }
    case .done(let shell, let id, let status, let durationMs, _):
      let key = Self.shellKey(shell, id)
      if let row = shellRows[key], var run = shellRuns[row] {
        run.status = status
        run.durationMs = durationMs
        shellRuns[row] = run
        if let index = entries.firstIndex(where: { $0.id == row }),
          case .shell(let command, let shared, let output, nil) = entries[index].content
        {
          entries[index].content = .shell(
            command: command, shared: shared, output: output, code: status)
        }
      } else if let call = pendingShellCalls.first(where: { $0.value.shell == shell && $0.value.id == id })?.key {
        pendingShellCalls[call]?.status = status
        pendingShellCalls[call]?.durationMs = durationMs
      }
    case .output, .size:
      break
    }
  }

  private func attach(_ run: ShellRun, toRow row: Int) {
    shellRuns[row] = run
    shellRows[Self.shellKey(run.shell, run.id)] = row
  }

  /// The transcript as plain text: for the phone's screen view.
  public var plainText: String {
    var lines: [String] = []
    for entry in entries where entry.content != .historyEnd {
      lines.append(text(entry.content))
    }
    if let gate {
      switch gate {
      case .approve(let command, _):
        let choices = heldReadPassHost == nil ? "[y/N/5]" : "[y/N/r]"
        lines.append("Approve? \(command) \(choices)")
      case .reply(let request): lines.append("Micah asks: \(request)")
      case .prompt, .shell: break
      }
    }
    return lines.joined(separator: "\n")
  }

  /// One entry as text, in the shape `plainText` writes it — the substance a Copy
  /// grabs, even where the row on screen summarizes (a
  /// collapsed tool row). The divider is not text ("" — callers skip it).
  public func text(_ content: Content) -> String {
    switch content {
    case .answer(let text), .stray(let text), .diagnostic(let text),
      .status(let text):
      return text
    case .notice(let text, _, _): return text
    case .submission(let text): return "› " + text
    case .harnessLine(let text, let origin): return "› (\(origin)) " + text
    case .editorContext(let chip): return "  [" + chip + "]"
    case .decision(let text): return "› " + text
    case .tool(let name, let args, _, _, _):
      return "⏺ \(name)" + (args.isEmpty ? "" : " \(args)")
    case .progress(let text, let done): return text + (done ?? "")
    case .shell(let command, let shared, let output, let code):
      var lines = [(shared ? "$$ " : "$ ") + command]
      if !output.isEmpty {
        lines.append(output.hasSuffix("\n") ? String(output.dropLast()) : output)
      }
      if let code, code != 0 { lines.append("[exit code \(code)]") }
      return lines.joined(separator: "\n")
    case .historyEnd: return ""
    case .conversationDivider(let id, let fresh): return Self.dividerLabel(id: id, fresh: fresh)
    case .turnUsage(let usage): return usage.summary
    case .shown(let label, let show): return "\(label)\n" + show.text
    }
  }

  /// The words on a conversation divider: "Conversation tabs", "Conversation 093512 (new)".
  nonisolated public static func dividerLabel(id: String, fresh: Bool) -> String {
    "Conversation \(id)" + (fresh ? " (new)" : "")
  }

  /// The transcript as text from the entry with `id` on (its own text first) — the
  /// row menu's "Copy from Here". Nil when no entry carries that id (already scrolled
  /// out, or the pane moved on).
  public func text(fromEntry id: Entry.ID) -> String? {
    guard
      let index = entries.firstIndex(where: { $0.id == id })
    else { return nil }
    return
      entries[index...]
      .filter { $0.content != .historyEnd }
      .map { text($0.content) }
      .joined(separator: "\n")
  }

  /// A replayed row's time: its entry's `at`, by the row's index in the replay.
  private func replayedAt(_ index: Int) -> Date? {
    pendingExtras.rowAt[index].flatMap(TurnUsage.date(fromRecordTime:))
  }

  /// A live row: timed by the entry that drew it, else by its arrival.
  private func append(_ content: Content) {
    append(content, at: liveAt ?? now())
  }

  private func append(_ content: Content, at: Date?) {
    entries.append(Entry(id: nextID, content: content, at: at))
    nextID += 1
    let cap = maxEntries + prependedRows
    let rows = entries.count - (hasNote ? 1 : 0)
    // Not while earlier rows are on their way: they ask before the oldest row, and a trim
    // meanwhile would leave a gap; the next row trims.
    if rows > cap, !isLoadingEarlier, !(replaying && pendingReason == .more) {
      dropFront(rows - cap)
    }
  }

  /// There is an "earlier entries not shown" note among the entries (first, or after a notice
  /// that came before the replay); it is not a row of the conversation.
  private var hasNote: Bool { omittedNoteID != nil }

  /// Trims the earlier rows, for a pane that has been hidden a while (since 6.17.0): the
  /// oldest rows go until at most `keep` remain (at least one stays; the "earlier entries
  /// not shown" note isn't counted), as the `maxEntries` cap trims. The cut is at a record
  /// boundary (rows of one record go together, so it may leave a few more than `keep`), and
  /// what it drops can be fetched again: `earlierOmitted` grows by the records dropped, and
  /// the note says so, while a replayed row is left to ask before (live rows have no
  /// record `seq`: with none left, nothing is offered). A caller with a hidden pane calls
  /// this (and may lower `maxEntries` too, which only bites on the next appended row).
  /// Returns how many rows went, the note included when it went; 0 when there were no more
  /// than `keep`, or while a request for earlier rows is on its way (`isLoadingEarlier`, or
  /// its replay arriving): they would land above the trimmed rows with a gap, so the caller
  /// tries again once they are drawn.
  @discardableResult
  public func trimEarlier(to keep: Int) -> Int {
    guard !isLoadingEarlier, !(replaying && pendingReason == .more) else { return 0 }
    let hadNote = hasNote
    let excess = entries.count - (hadNote ? 1 : 0) - max(keep, 1)
    guard excess > 0 else { return 0 }
    let dropped = dropFront(excess)
    // The rows prepended by a Show Earlier sit first, so they went first: the cap's room
    // for them shrinks with them (the cap's own trim leaves it, as before).
    prependedRows = max(prependedRows - dropped, 0)
    return dropped + (hadNote && omittedNoteID == nil ? 1 : 0)
  }

  /// Removes the `requested` oldest rows (after the omitted note), or a few more to end at a
  /// record boundary, and what is kept for them; at least one row stays, and none go when
  /// the boundary would take them all. Returns how many went. `oldestSeq` becomes the
  /// oldest replayed row left, and `earlierOmitted` grows by the records dropped, so a
  /// `replay-more` asks for them again; with no replayed row left, both reset.
  @discardableResult
  private func dropFront(_ requested: Int) -> Int {
    // The note is not a row: it is set aside while the rows go, and comes back first.
    let note = omittedNoteID.flatMap { id in
      entries.firstIndex(where: { $0.id == id }).map { (at: $0, entry: entries.remove(at: $0)) }
    }
    let count = dropRows(requested)
    guard count > 0 else {
      if let note { entries.insert(note.entry, at: note.at) }
      return 0
    }
    omittedNoteID = nil
    if drawingReplay { noteStale = true } else { refreshOmittedNote(reusing: note?.entry.id) }
    return count
  }

  /// The rows part of `dropFront`: the note is not among the entries.
  private func dropRows(_ requested: Int) -> Int {
    var count = min(requested, entries.count - 1)
    guard count > 0 else { return 0 }
    if let last = rowSeq[entries[count - 1].id] {
      while count < entries.count, rowSeq[entries[count].id] == last { count += 1 }
      if count >= entries.count { return 0 }
    }
    if !rowSeq.isEmpty {
      for entry in entries[..<count] { rowSeq[entry.id] = nil }
    }
    entries.removeSubrange(..<count)
    if let old = oldestSeq {
      if let new = entries.lazy.compactMap({ self.rowSeq[$0.id] }).first {
        earlierOmitted += max(new - old, 0)
        oldestSeq = new
      } else {
        oldestSeq = nil
        earlierOmitted = 0
      }
    }
    pruneKept()
    return count
  }

  /// The "earlier entries not shown" note after a trim took it off: put back first, with its
  /// figure made current (under `id` when it had one), when earlier entries can be fetched;
  /// left off when they can't.
  private func refreshOmittedNote(reusing id: Int? = nil) {
    guard oldestSeq != nil, earlierOmitted > 0 else { return }
    let noteID = id ?? nextID
    if id == nil { nextID += 1 }
    entries.insert(
      Entry(id: noteID, content: .status(MicaReplay.omittedNote(earlierOmitted))), at: 0)
    omittedNoteID = noteID
  }

  /// Lets go of what is kept for the rows that went.
  private func pruneKept() {
    // What is kept for a row goes with it: by the ids still shown (a Show Earlier's rows sit
    // first with the newest ids). A running call's live output is the biggest of these.
    // Most of the time they are all empty, and the set is not worth building.
    let keepsAnything = !compactions.isEmpty || !network.isEmpty || !shellRuns.isEmpty || !liveOutput.isEmpty
      || !callResults.isEmpty || !toolRows.isEmpty || !netRows.isEmpty || openToolID != nil
    guard keepsAnything else { return }
    let shown = Set(entries.map(\.id))
    if !compactions.isEmpty { compactions = compactions.filter { shown.contains($0.key) } }
    if !network.isEmpty { network = network.filter { shown.contains($0.key) } }
    if !shellRuns.isEmpty {
      shellRuns = shellRuns.filter { shown.contains($0.key) }
      shellRows = shellRows.filter { shown.contains($0.value) }
    }
    if !liveOutput.isEmpty { liveOutput = liveOutput.filter { shown.contains($0.key) } }
    if !callResults.isEmpty { callResults = callResults.filter { shown.contains($0.key) } }
    if !toolRows.isEmpty { toolRows = toolRows.filter { shown.contains($0.value) } }
    if !netRows.isEmpty { netRows = netRows.filter { shown.contains($0.value) } }
    if let open = openToolID, !shown.contains(open) { openToolID = nil }
  }
}
