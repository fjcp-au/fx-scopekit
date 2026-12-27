import Foundation

import MacsSharedCore

// The attention enum lives in MacsSharedCore (the phone decodes the same strings from
// RemoteEntry.attention through it); MICA's protocol spelling is a typealias, so every
// existing name keeps compiling on both apps.
public typealias MicaAttention = ToolAttention

// MICA's JSONL protocol, versions 1 and 2 (`fx-microharness`, the protocol core — MICA 1.40.0
// gained JSONL mode behind `--jsonl`, and 1.46.0 made it the only mode, dropping the last
// invocation flags): one JSON object per line each way, tagged by `type` in kebab-case. The
// specification is `docs/protocol.md` in the fx-microharness repo; the serde types are
// fx-microprotocol's `crates/micro-protocol/src/ui_events.rs`.
//
// Version 2 (MICA's conversation record) changes `history`: a whole record entry of any
// kind (`MicaRecordEntry`), replayed at session start only and ended by `history-done`;
// a mid-session switch sends `conversation-divider` instead. Version 1's `history`
// (`{role, text}`, which MACS never drew) decodes to `.unknown` as before.
//
// Additions within version 2 (MICA 1.57.0's catalog): `answer-delta`, `tool-result`,
// `provider-changed`, `approval-declined` and `usage`, and `tool-banner`'s `tool` and
// `arguments`. `hello`'s `ui` (the terminal UI's settings, for the client that owns the
// core's terminal) is ignored: the spec lets every other client skip it.
//
// Replay requests and live entries (fx-microprotocol 1.70.0, segment-format.md's "Replay and
// the divider"), named in `hello.features` as `replay-requests` and `live-entries`: every
// replay is bracketed, `history-begin` to `history-done`, a switch replays the new
// conversation, inbound `replay` and `replay-more` ask for one, and `entry` carries the
// human's submission (and a `$$` run) as MICA files it.
//
// Additive-first, as the spec asks of a client: an unknown type, or a known one missing
// its fields, decodes to `.unknown` and is skipped; unknown fields are ignored; a missing
// optional field takes its default.

public enum MicaVoice: String, Codable, Equatable, Sendable {
  /// MICA's own harness lines (green in the terminal).
  case harness
  case plain
}

/// How serious a `notice` is (fx-microharness c26a851): `warning` when something needs a
/// look but the session carries on, `error` when something failed. MICA omits `info`.
public enum MicaSeverity: String, Codable, Hashable, Sendable {
  case info
  case warning
  case error
}

/// The `title` event's activity. The protocol sends only `idle` and `working`; the other
/// three are a TUI's (the `approve` and `reply` requests carry the same news), and are
/// decoded only so a terminal-shaped line isn't lost.
public enum MicaActivity: String, Equatable, Sendable {
  case idle
  case away
  case working
  case question
  case approval
}

/// One line MICA wrote on stdout: an event, or a gate request it now blocks on.
public enum MicaMessage: Equatable, Sendable {
  /// Always the first line. `protocolVersion` is bumped only for a breaking change;
  /// `features` names additions a client may need to know about (`MicaFeature`).
  case hello(protocolVersion: Int, version: String, features: [String], ui: MicaHelloUI? = nil)
  case answer(text: String)
  /// The next piece of a reply while it streams. Concatenated, a reply's deltas are its
  /// `answer`, which still follows whole.
  case answerDelta(text: String)
  /// The next piece of the model's thinking, as plain text (fx-microprotocol's `thinking-delta`).
  /// Optional, and never followed by a whole version; live only, never kept.
  case thinkingDelta(text: String)
  /// `severity` is nil when the line carries none: MICA omits `info`. A value this
  /// build doesn't know reads as `info`, as the protocol says.
  /// `net` is a session-proxy report's structured form (fx-microharness b35f239), on
  /// the `[net: …]` lines; nil on any other notice.
  case notice(
    text: String, voice: MicaVoice, blankAfter: Bool, separate: Bool,
    severity: MicaSeverity? = nil, net: NetReport? = nil)
  case thinkingDot
  /// A tool call is starting. `name` and `args` are the display label and arguments;
  /// `tool` (the canonical name, empty outside a model's call) and
  /// `arguments` (the model's own arguments object) carry the call itself. `call`
  /// (fx-microprotocol 1.81.0) is the call's id, which its `toolOutput` and `toolResult`
  /// carry too; nil outside a model's call. `sandboxed` (fx-microprotocol 7.16.0) is false
  /// when the call runs on the host (an `unsandboxed: true` argument, an `-unsandboxed` tool,
  /// every always-host tool), true when it runs in the sandbox, nil when MICA says nothing.
  case toolBanner(
    name: String, args: String, attention: MicaAttention, tool: String = "",
    arguments: [String: MicaJSONValue]? = nil, call: String? = nil, sandboxed: Bool? = nil)
  /// The call the last `toolBanner` announced has ended (the one with the same `call`,
  /// when it has one): `ok` false for an error, a declined or interrupted call, or a
  /// non-zero exit; `summary` is one short line.
  /// `output` (fx-microprotocol 7.20.0) is the text the model got, cut to its first and last
  /// bytes with a `[... N bytes left out ...]` marker (as a replay cuts it); empty when the
  /// harness sent none. `outputBytes` is the full length, nil when the output was not cut.
  /// `show` (fx-microprotocol 8.1.0, item 084235) is the text the human is to read as it is,
  /// drawn as a card under the call; nil when the call showed none.
  case toolResult(
    tool: String, ok: Bool, summary: String, call: String? = nil, output: String = "",
    outputBytes: Int? = nil, show: ShownText? = nil)
  /// A running call's new output (fx-microprotocol 1.81.0, `docs/tool-output.md`), for
  /// display only: `text` (ANSI stripped, `\r` kept) from `stream`; `dropped` bytes a
  /// throttle skipped before it (0 when none); `tail` when it's the call's tail for a
  /// watcher that attached mid-call, replacing what's held for the call. None comes
  /// after the call's `toolResult`.
  case toolOutput(
    call: String, stream: MicaOutputStream, text: String, dropped: Int = 0, tail: Bool = false)
  /// A line completed in place by the matching `progressDone`.
  case progress(text: String)
  case progressDone(text: String, blankAfter: Bool)
  /// `narration` marks a line that only narrates the call its `toolBanner` just
  /// announced (`runs: …`, `reads …`; fx-microharness d64edb8); false when omitted.
  /// `net`: as on `notice`, the `net: …` activity line's report.
  case activityEvent(text: String, narration: Bool = false, net: NetReport? = nil)
  case title(activity: MicaActivity)
  case blankLine
  /// The current conversation; an empty `id` is valid (no conversation yet). `id` is
  /// for display (from protocol 2 the short ID: the slug, else the stamp's time);
  /// `stamp` (`2026-10-31-093512+1100`, since fx-microharness 8bec8d3) is unique and
  /// survives renames, so it's what a relaunch names. Nil when MICA sends none.
  case conversationChanged(id: String, stamp: String? = nil)
  /// The current conversation's working directory (fx-microprotocol 1.62.0), in
  /// `Workdir`'s form (`.` or `docs/fixtures`): after every `conversationChanged`, and
  /// whenever it changes (a top-level `cd` in `run-shell`, or the human's `$ cd`).
  /// `home` (fx-microprotocol 6.8.0, `docs/agent-home.md`) is the agent's home directory in
  /// the same form, sent with every one, the default too; nil from an older MICA. The row
  /// sits at the home (`WorkdirTree.place`).
  case cwdChanged(cwd: String, home: String? = nil)
  /// `/open-file-viewer` (fx-microprotocol 1.84.0; `open-file` before): the harness that spawned this MICA starts a
  /// viewer session for the file; any other client skips it. `path` is relative to the
  /// microspace root, `/`-separated, resolved and checked by MICA. Sent only under a
  /// harness whose `harness` line named the `viewer` feature. `window` (fx-microprotocol
  /// 8.24.0, design 095948) asks for a new window of its own for the viewer: false when the
  /// line has none, as from an older MICA. The pane's side-slot handler skips one with it true.
  case openFile(path: String, window: Bool = false)
  /// `/open-file-editor` (fx-microprotocol 1.84.0): the harness starts an editor session
  /// for the file, as `openFile` a viewer. Sent only under a harness whose `harness`
  /// line named the `editor` feature; it reaches the agent's watchers too, for the
  /// transcript's line.
  case openFileEditor(path: String)
  /// A replay begins (`replay-requests`): the `history` lines up to `historyDone` are
  /// the replay of `conversation` (a stamp; empty when there is none). `reason` says
  /// whether it is whole (`start`, `switch`, `request`) or older entries to prepend
  /// (`more`); `MicaTranscript` clears for a switch or a request;
  /// `tag` echoes the request's own, nil when it had none.
  case historyBegin(conversation: String, reason: MicaReplayReason, tag: String? = nil)
  /// Version 2: one entry of the current segment, replayed at session start, oldest
  /// first. An entry of a kind MACS doesn't know arrives as `.unknown(kind:)`.
  case history(MicaRecordEntry)
  /// Version 2: the replay is over; `omitted` earlier entries were not sent (the cap).
  /// Always sent at session start, even with no `history` before it.
  case historyDone(omitted: Int)
  /// An entry MICA has just filed that no other live event shows (`live-entries`): the
  /// human's submission (`user`), a `$$` run (`shell`). Every watcher draws the
  /// submission from it, the sender included.
  case entry(MicaRecordEntry)
  /// Version 2: the session switched conversations mid-session; nothing of the new
  /// one's past is replayed. `fresh` when it has no entries yet.
  case conversationDivider(id: String, fresh: Bool)
  /// The inference provider in use: at startup, and whenever it changes.
  /// `usageLimits` (fx-microprotocol 1.109.0) says whether the provider reports account
  /// usage figures (a subscription: a `usage-limits` event will come) or not (an API
  /// key: none from this provider); nil when the core doesn't say, so keep the placeholder
  /// as it was.
  /// `tier` (fx-microprotocol 6.8.0, `docs/model-tiers.md`) is the model tier the agent
  /// runs, when it pins one (`large`); nil otherwise, or from an older MICA.
  /// `account` (fx-microprotocol 6.17.0, `docs/claude-accounts.md`) is the Claude account's
  /// name, when the agent runs on a named one; nil when left out, or from an older MICA.
  /// Untrusted: control characters dropped, cut to 32 (`UntrustedText`).
  /// `emergency` (fx-microprotocol's `docs/emergency-provider.md`) is true when the agent runs
  /// on the emergency provider now (the wire sends it only when true, with every
  /// `provider-changed`); `emergencyProvider` is the emergency provider the agent's microspace
  /// names (`fireworks`), nil when none is set: a front end offers the switch from it alone.
  /// Untrusted like `account`.
  /// `displayName` (`display_name`, fx-microprotocol 7.17.0, `docs/provider-display-names.md`)
  /// is the provider's name as a person reads it (`Claude Code`); `model` is the model's whole
  /// id (`accounts/fireworks/models/glm-5p3-flash`): a reader shows its last `/` segment.
  /// Both nil when left out, or from an older MICA; `name` stays the label, never parsed.
  /// Untrusted: control characters dropped, cut to `UntrustedText.displayNameMax` and
  /// `UntrustedText.modelMax`.
  case providerChanged(
    name: String, usageLimits: Bool? = nil, tier: String? = nil, account: String? = nil,
    emergency: Bool = false, emergencyProvider: String? = nil, displayName: String? = nil,
    model: String? = nil)
  /// An approval declined without asking. The terminal UI's alone: a client without a
  /// terminal of its own gets `approve` requests instead, so MACS never sees it.
  case approvalDeclined(command: String)
  /// One request/response pair's token cost, when the model's reply completes.
  case usage(MicaUsage)
  /// The account's usage limits (fx-microprotocol 1.79.0): state, not conversation, sent
  /// whenever the core sees new figures, and replayed by a harness to a late watcher.
  case usageLimits(MicaUsageLimits)
  /// The account's extra usage (fx-microprotocol 6.9.0, `docs/usage-limits.md`): a last-value
  /// event beside `usageLimits`, money as integer minor units with their currency. Absent
  /// figures are unknown, never zero.
  case usageSpend(UsageSpend)
  /// A `$` or `$$` line's run, its output streamed. fx-macroscope runs the line itself
  /// (answering the `shell` gate) and builds these events for its own transcript
  /// (`ProtocolPane`); MICA doesn't send them, so they are not decoded from the wire.
  case shellStarted(command: String, shared: Bool)
  case shellOutput(text: String)
  case shellDone(command: String, code: Int)

  // Gate requests: MICA blocks until the matching reply comes back.

  /// Ready for the next submission. `conversation` is the current conversation's ID;
  /// A `time` field on the wire (MICA stopped sending it) is ignored on decode.
  /// `cacheExpiresAt` (`cache_expires_at`, fx-microprotocol 1.92.0) is when the prompt
  /// cache expires, so a reply before then is cheap; nil when the provider states no
  /// lifetime.
  ///
  /// `tokens` and `maxTokens` (`tokens`, `max_tokens`; 075218, the context-per-call warning) are
  /// the input size of the agent's last request and the recommended maximum, from the micro
  /// harness's setting (0: the warning is off). Nil from an older micro harness: no new figure,
  /// a front end keeps the last. A compaction or a clear sends `tokens` 0.
  ///
  /// `estimate` (`estimate: true`, 175631) says `percent` and `tokens` are the micro harness's
  /// estimate of the starting context, before any real call; false when absent.
  case prompt(
    percent: Int, provider: String, conversation: String,
    cacheExpiresAt: Date? = nil, tokens: Int? = nil, maxTokens: Int? = nil,
    estimate: Bool = false)
  /// The context percentage and cache expiry as the core reports them, mid-turn
  /// (`context-status`, fx-microprotocol 1.103.0). Both optional; a front end keeps the
  /// last value of each and the next `prompt` overrides them. Not a gate request.
  /// `tokens` and `maxTokens` as on `prompt`, sent when a core has just reported a usage.
  /// `estimate` as on `prompt`: the figures are an estimate until the first real call.
  case contextStatus(
    percent: Int?, cacheExpiresAt: Date?, tokens: Int? = nil, maxTokens: Int? = nil,
    estimate: Bool = false)
  /// A usage limit stopped the agent, or lifted (`limit`, fx-microprotocol 6.6.0,
  /// `docs/limits.md`): state, not conversation, the last value, replayed to a late watcher;
  /// nil is the bare event, not limited. Sent by a harness's MICA; not a gate request.
  case limit(MicaLimit?)
  /// `ask` (fx-microprotocol 1.109.0, `docs/ask-id.md`) is the id a harness that
  /// forwards the gate stamped on it, opaque: compared for equality and sent back as it
  /// is (maha's `decide`). MICA itself never sets it; nil when none.
  ///
  /// `readPassHost` (fx-microprotocol's `docs/read-pass-answer.md`, since 6.16.0) says the
  /// harness offers the read pass at this prompt, so `r` is a valid answer: nil when it
  /// is not offered, the host the pass would cover when it is, and empty when it is offered
  /// with no host to name (`chrome-tabs`). Opaque: shown, never parsed.
  ///
  /// `choices` (`choices` and `default`, fx-microprotocol 6.6.0) offers more than yes and no
  /// (the cold-resume gate): the answer is the chosen id. Nil from an older MICA and for a
  /// plain gate: y/N.
  ///
  /// `fiveMinutes` (`five_minutes`, fx-microprotocol 8.19.0, `docs/approve-five-minutes.md`) says
  /// whether a `5` opens the five-minute pass at this gate: `true` it does, `false` it
  /// approves this call alone. Nil from an older micro harness: a client falls back to
  /// `ApprovalOffer`'s own rules.
  case approve(
    command: String, detail: String, ask: String? = nil, readPassHost: String? = nil,
    choices: MicaChoices? = nil, fiveMinutes: Bool? = nil)
  case reply(request: String, ask: String? = nil)
  /// A `$`/`$$` line's gate (MICA 1.46.0): MICA asks whether the client will run the
  /// command itself. MACS does (4 Nov), and answers with `MicaInput.shell`: MICA never
  /// runs the human's line. `command` is empty for a bare `$` or `$$`. `cwd` is where to
  /// run it (fx-microprotocol 1.65.0): the conversation's working directory, in
  /// `Workdir`'s form.
  case shell(command: String, shared: Bool, cwd: String)

  // File sessions (fx-microprotocol 1.94.0, `docs/file-sessions.md`): decoded only, as
  // types; nothing acts on them yet.

  /// A frame for the file's view, from MICA in file mode: an editor frame up.
  case viewInput(EditorInput)
  /// MICA renamed the session's file (`from`, `to` relative to the microspace root).
  case fileMoved(from: String, to: String)

  case unknown(type: String)

  /// Whether MICA now waits for a reply to this message.
  public var isGateRequest: Bool {
    switch self {
    case .prompt, .approve, .reply, .shell: true
    default: false
    }
  }

  /// The message on `line`; nil when the line isn't a JSON object with a string `type`.
  /// MICA's stdout carries nothing else, but a dotfile run by the launching shell may
  /// still print there.
  public init?(line: String) {
    guard let data = line.data(using: .utf8),
      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return nil }
    self.init(object: object)
  }

  /// The message an already-decoded JSON object holds; nil without a string `type`.
  public init?(object: [String: Any]) {
    guard let type = object["type"] as? String else { return nil }
    self = Self.decode(type: type, Fields(object)) ?? .unknown(type: type)
  }

  private static func decode(type: String, _ f: Fields) -> MicaMessage? {
    switch type {
    case "hello":
      guard let p = f.int("protocol"), let v = f.string("version") else { return nil }
      return .hello(
        protocolVersion: p, version: v, features: f.strings("features"),
        ui: MicaHelloUI(object: f.object))
    case "answer":
      return f.string("text").map { .answer(text: $0) }
    case "answer-delta":
      return f.string("text").map { .answerDelta(text: $0) }
    case "thinking-delta":
      return f.string("text").map { .thinkingDelta(text: $0) }
    case "notice":
      guard let text = f.string("text"), let voice = f.string("voice"),
        let blankAfter = f.bool("blank_after")
      else { return nil }
      return .notice(
        text: text, voice: MicaVoice(rawValue: voice) ?? .plain,
        blankAfter: blankAfter, separate: f.bool("separate") ?? false,
        severity: f.string("severity").map { MicaSeverity(rawValue: $0) ?? .info },
        net: f.object("net").flatMap(NetReport.init(object:)))
    case "thinking-dot": return .thinkingDot
    case "tool-banner":
      guard let name = f.string("name"), let args = f.string("args"),
        let attention = f.string("attention")
      else { return nil }
      return .toolBanner(
        name: name, args: args,
        attention: ToolAttention(rawValue: attention) ?? .plain,
        tool: f.string("tool") ?? "",
        arguments: f.object("arguments").map(MicaJSONValue.object(from:)), call: f.call,
        sandboxed: f.bool("sandboxed"))
    case "tool-result":
      guard let tool = f.string("tool"), let ok = f.bool("ok"),
        let summary = f.string("summary")
      else { return nil }
      return .toolResult(
        tool: tool, ok: ok, summary: summary, call: f.call, output: f.string("output") ?? "",
        outputBytes: f.int("output_bytes").flatMap { $0 >= 0 ? $0 : nil },
        show: ShownText.decode(from: f))
    case "tool-output":
      guard let call = f.call, let text = f.string("text"), let stream = f.string("stream")
      else { return nil }
      return .toolOutput(
        call: call, stream: MicaOutputStream(wire: stream), text: text,
        dropped: max(f.int("dropped") ?? 0, 0), tail: f.bool("tail") ?? false)
    case "progress":
      return f.string("text").map { .progress(text: $0) }
    case "progress-done":
      guard let text = f.string("text"), let blankAfter = f.bool("blank_after") else { return nil }
      return .progressDone(text: text, blankAfter: blankAfter)
    case "activity-event":
      return f.string("text").map {
        .activityEvent(
          text: $0, narration: f.bool("narration") ?? false,
          net: f.object("net").flatMap(NetReport.init(object:)))
      }
    case "title":
      return f.string("activity").flatMap(MicaActivity.init).map { .title(activity: $0) }
    case "blank-line": return .blankLine
    case "conversation-changed":
      let stamp = f.string("stamp").flatMap { $0.isEmpty ? nil : $0 }
      return f.string("id").map { .conversationChanged(id: $0, stamp: stamp) }
    case "cwd-changed":
      let home = f.string("home").flatMap { $0.isEmpty ? nil : $0 }
      return f.string("cwd").map { .cwdChanged(cwd: $0, home: home) }
    case "open-file-viewer":
      return f.string("path").map { .openFile(path: $0, window: f.bool("window") ?? false) }
    case "open-file-editor":
      return f.string("path").map { .openFileEditor(path: $0) }
    case "history-begin":
      guard let conversation = f.string("conversation"), let reason = f.string("reason")
      else { return nil }
      return .historyBegin(
        conversation: conversation,
        reason: MicaReplayReason(wire: reason),
        tag: f.string("tag").flatMap { $0.isEmpty ? nil : $0 })
    case "history":
      return f.object("entry").flatMap(MicaRecordEntry.init(object:)).map { .history($0) }
    case "entry":
      return f.object("entry").flatMap(MicaRecordEntry.init(object:)).map { .entry($0) }
    case "history-done":
      return f.int("omitted").map { .historyDone(omitted: $0) }
    case "conversation-divider":
      guard let id = f.string("id") else { return nil }
      return .conversationDivider(id: id, fresh: f.bool("fresh") ?? false)
    case "provider-changed":
      return f.string("name").map {
        .providerChanged(
          name: $0, usageLimits: f.bool("usage_limits"),
          tier: f.string("tier").flatMap { $0.isEmpty ? nil : $0 },
          account: UntrustedText.display(f.string("account")),
          emergency: f.bool("emergency") ?? false,
          emergencyProvider: UntrustedText.display(f.string("emergency_provider")),
          displayName: UntrustedText.display(
            f.string("display_name"), max: UntrustedText.displayNameMax),
          model: UntrustedText.display(f.string("model"), max: UntrustedText.modelMax))
      }
    case "approval-declined":
      return f.string("command").map { .approvalDeclined(command: $0) }
    case "usage-limits":
      return MicaUsageLimits(object: f.object).map { .usageLimits($0) }
    case "usage-spend":
      return UsageSpend(object: f.object).map { .usageSpend($0) }
    case "usage":
      return .usage(MicaUsage(object: f.object))
    case "prompt":
      guard let percent = f.int("percent"), let provider = f.string("provider"),
        let conversation = f.string("conversation")
      else { return nil }
      return .prompt(
        percent: percent, provider: provider, conversation: conversation,
        cacheExpiresAt: f.string("cache_expires_at").flatMap(TurnUsage.date(fromRecordTime:)),
        tokens: f.int("tokens"), maxTokens: f.int("max_tokens"),
        estimate: f.bool("estimate") ?? false)
    case "context-status":
      return .contextStatus(
        percent: f.int("percent"),
        cacheExpiresAt: f.string("cache_expires_at").flatMap(TurnUsage.date(fromRecordTime:)),
        tokens: f.int("tokens"), maxTokens: f.int("max_tokens"),
        estimate: f.bool("estimate") ?? false)
    case "approve":
      guard let command = f.string("command"), let detail = f.string("detail") else { return nil }
      return .approve(
        command: command, detail: detail, ask: f.string("ask"),
        readPassHost: f.string("read_pass_host"), choices: MicaChoices.decode(f),
        fiveMinutes: f.bool("five_minutes"))
    case "limit":
      return .limit(f.object("limit").map(MicaLimit.init(object:)))
    case "reply":
      return f.string("request").map { .reply(request: $0, ask: f.string("ask")) }
    case "shell":
      guard let command = f.string("command"), let shared = f.bool("shared"),
        let cwd = f.string("cwd")
      else { return nil }
      return .shell(command: command, shared: shared, cwd: cwd)
    case "view-input":
      return f.object("payload").flatMap(EditorInput.init(object:)).map { .viewInput($0) }
    case "file-moved":
      guard let from = f.string("from"), let to = f.string("to") else { return nil }
      return .fileMoved(from: from, to: to)
    default: return nil
    }
  }

  /// Typed reads of a decoded object. JSONSerialization hands numbers and booleans over
  /// as NSNumber, so `bool` and `int` check which one they got.
  struct Fields {
    let object: [String: Any]
    init(_ object: [String: Any]) { self.object = object }

    func string(_ key: String) -> String? { object[key] as? String }

    func strings(_ key: String) -> [String] { object[key] as? [String] ?? [] }

    func object(_ key: String) -> [String: Any]? { object[key] as? [String: Any] }

    /// A tool call's `call` id; nil when absent or empty.
    var call: String? { string("call").flatMap { $0.isEmpty ? nil : $0 } }

    func bool(_ key: String) -> Bool? {
      guard let number = object[key] as? NSNumber, number.isBoolean else { return nil }
      return number.boolValue
    }

    func double(_ key: String) -> Double? {
      guard let number = object[key] as? NSNumber, !number.isBoolean else { return nil }
      return number.doubleValue
    }

    func int(_ key: String) -> Int? {
      guard let number = object[key] as? NSNumber, !number.isBoolean else { return nil }
      return number.intValue
    }
  }
}

/// Which pipe a `tool-output`'s text came from.
public enum MicaOutputStream: String, Equatable, Hashable, Sendable {
  case stdout
  case stderr

  /// Leniently: anything but `stderr` is stdout.
  init(wire: String?) { self = wire == "stderr" ? .stderr : .stdout }
}

/// The `usage` event's token counts and timings. Every field is optional: MICA omits what
/// the provider didn't report.
public struct MicaUsage: Equatable, Sendable {
  /// Prompt tokens, whole (cache reads and writes included).
  public var input: Int?
  /// Anthropic-style cache hits and writes.
  public var cacheRead: Int?
  public var cacheCreated: Int?
  /// OpenAI-style cached prompt tokens, a subset of `input`.
  public var cached: Int?
  /// Completion tokens, whole (`reasoning` included).
  public var output: Int?
  public var reasoning: Int?
  /// The whole request's wall time, and the time to first token.
  public var latencyMS: Int?
  public var ttftMS: Int?

  public init(
    input: Int? = nil, cacheRead: Int? = nil, cacheCreated: Int? = nil, cached: Int? = nil,
    output: Int? = nil, reasoning: Int? = nil, latencyMS: Int? = nil, ttftMS: Int? = nil
  ) {
    self.input = input
    self.cacheRead = cacheRead
    self.cacheCreated = cacheCreated
    self.cached = cached
    self.output = output
    self.reasoning = reasoning
    self.latencyMS = latencyMS
    self.ttftMS = ttftMS
  }

  /// The figures in a decoded JSON object, as the `usage` event and an `assistant` record
  /// entry's `usage` name them (`input`, `cache_read`, `cache_created`, `cached`, `output`,
  /// `reasoning`, `latency_ms`, `ttft_ms`); a field that is absent or not a number is nil.
  init(object: [String: Any]) {
    let f = MicaMessage.Fields(object)
    self.init(
      input: f.int("input"), cacheRead: f.int("cache_read"),
      cacheCreated: f.int("cache_created"), cached: f.int("cached"), output: f.int("output"),
      reasoning: f.int("reasoning"), latencyMS: f.int("latency_ms"), ttftMS: f.int("ttft_ms"))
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

/// Why a replay was sent (`history-begin`'s `reason`): a whole replay to clear and draw,
/// or `more`, older entries to prepend.
public enum MicaReplayReason: String, Equatable, Sendable {
  /// Session start: a new session, a restart, opening a macrospace.
  case start
  /// A mid-session conversation switch: the new conversation's replay.
  case `switch`
  /// On request (`replay`): a watcher attaching late or reconnecting.
  case request
  /// Older entries (`replay-more`), for scrolling up.
  case more

  /// The wire's value; an unknown one from a newer MICA reads as `request`, as the spec
  /// says (a whole replay).
  public init(wire: String?) {
    self = wire.flatMap(Self.init(rawValue:)) ?? .request
  }

  /// Whether the replay replaces what is shown, rather than going above it.
  public var isWhole: Bool { self != .more }
}

/// The names `hello.features` may carry (fx-microprotocol 1.70.0). Every MICA since 1.70
/// sends both, so nothing checks them: a client behaves as if they're there.
public enum MicaFeature {
  /// Every replay is bracketed by `history-begin`, a switch replays the new
  /// conversation, and inbound `replay` and `replay-more` are answered.
  public static let replayRequests = "replay-requests"
  /// The `entry` event: the human's submission, as MICA files it.
  public static let liveEntries = "live-entries"
  /// MICA reads `line`'s `editor_context` (fx-microprotocol 1.93.0): send it, and show
  /// the composer's editor chip, only when `hello` names this.
  public static let editorContext = "editor-context"
  /// MICA takes a `pause` reply at its `prompt` gate (fx-microprotocol 1.109.0,
  /// `docs/pause.md`): show a pause control only when `hello` names this, and never send
  /// `pause` to a MICA that didn't (an older one fails to decode the line).
  public static let pause = "pause"
  /// MICA takes an `unpause` reply at its `prompt` gate (fx-microprotocol 5.17.0,
  /// `docs/pause.md`, "The unpause reply"): show an Unpause control only when `hello` names
  /// this, and never send `unpause` to a MICA that didn't (an older one fails to decode it).
  public static let unpause = "unpause"
}

/// The values a `line`'s `origin` may carry, and the `user` entry's after it
/// (fx-microprotocol 1.109.0, `docs/line-origin.md`). Absent means the human typed it;
/// any value, known or not, means the harness queued it.
public enum MicaOrigin {
  /// The harness's nudge to check macromail.
  public static let mail = "mail"
}

/// The names the inbound `harness` line's `features` may carry (fx-microprotocol 1.74.0).
public enum MicaHarnessFeature {
  /// The harness starts a viewer session for each `open-file-viewer`.
  public static let viewer = "viewer"
  /// The harness relaunches a MICA that writes `restart-requested` (maha 1.97.0), so
  /// `/restart` can hand the session over.
  public static let restartRequested = "restart-requested"
}

/// One line MACS writes on MICA's stdin. Send a reply only in answer to its gate: MICA
/// holds an early one for whatever gate comes next.
public enum MicaInput: Equatable, Sendable {
  /// Answers `prompt`: a message, a `/command`, a `$` line, or empty to resend; with
  /// what the user's focused editor or viewer shows, for a MICA that reads it
  /// (`MicaFeature.editorContext`). `shell`, for a `$` or `$$` line in a folder session
  /// (fx-microprotocol 1.95.0): the shell the user has chosen in the terminal, nil for
  /// shell `1` (and omitted from the wire then), which the harness runs it in.
  case line(String, editorContext: EditorContext? = nil, shell: String? = nil)
  /// Answers `prompt`: end the session.
  case quit
  /// Answers `approve` with the raw answer: `y`, `5` (a five-minute unsandboxed pass)
  /// or anything else for no, optionally followed by `: comment`.
  case decision(String)
  /// Answers `reply`.
  case answer(String)
  /// Answers a `shell` gate with the line MACS ran: its output as it came (stdout and
  /// stderr merged, ANSI codes left in) and its exit code, 130 when interrupted. For
  /// `$$`, MICA files it into the conversation. Where the line's shell finished
  /// (fx-microprotocol 1.65.0): `cwd` inside the microspace, in `Workdir`'s form, or
  /// `cwdOutside`, the absolute `pwd -P`, for MICA to refuse; neither when not known
  /// (MICA keeps the directory it had). Both are omitted from the wire when nil.
  case shell(
    command: String, output: String, code: Int, cwd: String? = nil, cwdOutside: String? = nil)
  /// Answers `prompt` only: go away, as a blank Enter past the threshold would
  /// (fx-microprotocol 1.109.0, `docs/pause.md`). Send it only to a MICA whose `hello`
  /// names `MicaFeature.pause`.
  case pause
  /// Answers `prompt` only: leave `away` (a pause, or blank Enters past the threshold):
  /// MICA zeroes its blank-Enter count and re-emits `title` with `activity` `idle` and the
  /// prompt gate; it files nothing and starts no turn (fx-microprotocol 5.17.0,
  /// `docs/pause.md`). Send it only to a MICA whose `hello` names `MicaFeature.unpause`.
  case unpause
  /// A line a harness queued itself (fx-microprotocol 1.109.0, `docs/line-origin.md`),
  /// with its `origin` (`mail` for the nudge to check macromail). Mirrored for the wire's
  /// sake: only a harness writes it; FXMacroscope's own typing is `line`. Answers `prompt`.
  case harnessLine(String, origin: String)
  /// ⌃C at a gate. At `prompt` it ends the session.
  case interrupted
  /// ⌃C: at a gate, as `interrupted`; otherwise it cuts short the turn or `$` command.
  case interrupt
  /// Asks for a replay of the current segment, at any time and outside the gates
  /// (`replay-requests`); `tag` comes back on its `history-begin`.
  case replay(tag: String? = nil)
  /// Asks for the entries before the one whose `seq` is `before`: the last `count` of
  /// them (nil: MICA's `replay-entries`). `conversation` (a stamp) makes MICA skip the
  /// request if that conversation is no longer current.
  case replayMore(before: Int, count: Int? = nil, conversation: String? = nil, tag: String? = nil)
  /// The "you're under a harness" line (fx-microprotocol 1.74.0): the first line a
  /// harness that spawns MICA writes, naming what it does with MICA's events
  /// (`MicaHarnessFeature`) and its own version. It answers no gate. Mirrored here for
  /// the wire's sake: only a harness writes it, never FXMacroscope, since a MICA told
  /// of a viewer feature sends `open-file-viewer` events that a direct client can't act on.
  case harness(features: [String], version: String? = nil)
  /// A frame from the file's view, to MICA in file mode (fx-microprotocol 1.94.0): an
  /// editor frame down, as JSON text (the editor process's own line, passed on).
  /// Mirrored for the wire: nothing sends it yet.
  case viewEvent(frame: String)
  /// The session's file was renamed (fx-microprotocol 1.94.0). Mirrored for the wire.
  case fileMoved(from: String, to: String)

  /// Whether this answers a gate. A replay request doesn't: MICA takes it at any time.
  public var isGateReply: Bool {
    switch self {
    case .replay, .replayMore, .harness, .viewEvent, .fileMoved: false
    default: true
    }
  }

  /// The line as written on the wire, without its newline.
  public var wireLine: String {
    let object: [String: Any] =
      switch self {
      case .line(let text, let context, let shell):
        Self.withOptional(
          ["type": "line", "text": text], ["editor_context": context?.object, "shell": shell])
      case .quit: ["type": "quit"]
      case .pause: ["type": "pause"]
      case .unpause: ["type": "unpause"]
      case .harnessLine(let text, let origin): ["type": "line", "text": text, "origin": origin]
      case .decision(let answer): ["type": "decision", "answer": answer]
      case .answer(let text): ["type": "answer", "text": text]
      case .shell(let command, let output, let code, let cwd, let cwdOutside):
        Self.shellReply(command: command, output: output, code: code, cwd: cwd, cwdOutside: cwdOutside)
      case .interrupted: ["type": "interrupted"]
      case .interrupt: ["type": "interrupt"]
      case .replay(let tag): Self.withOptional(["type": "replay"], ["tag": tag])
      case .replayMore(let before, let count, let conversation, let tag):
        Self.withOptional(
          ["type": "replay-more", "before": before],
          ["count": count, "conversation": conversation, "tag": tag])
      case .harness(let features, let version):
        Self.withOptional(["type": "harness", "features": features], ["version": version])
      case .viewEvent(let frame):
        [
          "type": "view-event",
          "payload": (try? JSONSerialization.jsonObject(with: Data(frame.utf8))) ?? [:],
        ]
      case .fileMoved(let from, let to): ["type": "file-moved", "from": from, "to": to]
      }
    let data = try! JSONSerialization.data(
      withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    return String(decoding: data, as: UTF8.self)
  }

  /// `object` plus each optional field that has a value.
  private static func withOptional(
    _ object: [String: Any], _ optional: [String: Any?]
  ) -> [String: Any] {
    var object = object
    for (key, value) in optional { if let value { object[key] = value } }
    return object
  }

  /// The `shell` reply's object: the directory fields only when known (MICA omits
  /// them otherwise).
  private static func shellReply(
    command: String, output: String, code: Int, cwd: String?, cwdOutside: String?
  ) -> [String: Any] {
    var object: [String: Any] = ["type": "shell", "command": command, "output": output, "code": code]
    if let cwd { object["cwd"] = cwd }
    if let cwdOutside { object["cwd_outside"] = cwdOutside }
    return object
  }
}

/// What a MICA process produced, as `MicaSession` delivers it.
public enum MicaOutput: Equatable, Sendable {
  /// A protocol line.
  case message(MicaMessage)
  /// A stdout line that isn't protocol, ANSI codes stripped.
  case stray(String)
  /// A stderr line, ANSI codes stripped: MICA's free text for humans, or ssh's.
  case diagnostic(String)
  /// The process ended (nil code: killed by a signal). Always the last output.
  case exited(Int32?)
}
