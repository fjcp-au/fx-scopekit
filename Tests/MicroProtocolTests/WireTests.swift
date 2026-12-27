import Foundation
import MicroProtocol
import Testing

/// The wire as MICA writes and reads it, from copies of each file's owner: a catalog of
/// every line type (`Fixtures/protocol-catalog.jsonl`, fx-microprotocol
/// `docs/protocol-catalog.jsonl` at `727f70e`, 8.29.0 unreleased) and one recorded session
/// (`Fixtures/protocol-session.jsonl`, fx-microharness `docs/protocol-session.jsonl` at
/// `c946270`, tag v3.31.0), each line `{"case", "dir", "wire"}`. Refresh the copies when either changes
/// (`FixtureDriftTests` fails until they match).
struct WireTests {
  static func fixture(_ name: String) throws -> URL {
    try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
  }

  /// One fixture line: catalog or session, out (MICA to client) or in, and the wire —
  /// an object, or the bare word `interrupt` as a string.
  struct FixtureLine {
    let isCatalog: Bool
    let isOutbound: Bool
    let wire: Any
  }

  static func fixtureLines() throws -> [FixtureLine] {
    let text = try ["protocol-catalog.jsonl", "protocol-session.jsonl"]
      .map { try String(contentsOf: fixture($0), encoding: .utf8) }.joined(separator: "\n")
    return try text.split(separator: "\n").map { line in
      let object = try #require(
        try JSONSerialization.jsonObject(with: Data(line.utf8), options: .fragmentsAllowed)
          as? [String: Any])
      return FixtureLine(
        isCatalog: object["case"] as? String == "catalog",
        isOutbound: object["dir"] as? String == "out", wire: try #require(object["wire"]))
    }
  }

  /// The catalog's outbound lines: every one decodes to a type MACS knows, less
  /// `conversation-deleted` (fx-microprotocol 1.77.0): MICA sends it only to a harness
  /// whose `harness` line names it, and MACS writes no `harness` line. The same goes for
  /// the harness's shells (`shell-run`, `shell-wait`, `shell-interrupt`, 1.95.0): MICA
  /// asks them only of a harness that names `shells`.
  @Test func everyCatalogLineDecodes() throws {
    let outbound = try Self.fixtureLines().filter { $0.isCatalog && $0.isOutbound }
    #expect(outbound.count >= 45)
    for line in outbound {
      let object = try #require(line.wire as? [String: Any])
      // `restart-requested` (1.97.0's) goes to the harness, which consumes it: no client sees it.
      if ["conversation-deleted", "restart-requested"].contains(object["type"] as? String) {
        continue
      }
      // `meta-changed` (fx-microprotocol 6.5.0, starring) goes to the harness, which applies it
      // to the summary and does not forward it: MACS never sees it, and an unknown type is
      // all it needs to be (`aMetaChangedIsToleratedAsUnknown`)
      if object["type"] as? String == "meta-changed" { continue }
      if Self.harnessShellTypes.contains(object["type"] as? String ?? "") { continue }
      let message = try #require(MicaMessage(object: object))
      if case .unknown(let type) = message { Issue.record("not decoded: \(type)") }
    }
  }

  /// `meta-changed` is MICA's event to its harness (never a client's); a client that did see
  /// one reads it as an unknown type and carries on.
  @Test func aMetaChangedIsToleratedAsUnknown() throws {
    let lines = try Self.fixtureLines().filter { $0.isCatalog && $0.isOutbound }
      .compactMap { $0.wire as? [String: Any] }
      .filter { $0["type"] as? String == "meta-changed" }
    #expect(lines.count >= 2, "starred true and false")
    for object in lines {
      #expect(MicaMessage(object: object) == .unknown(type: "meta-changed"))
    }
  }

  /// `worker` is MICA's event to its harness (never a client's), which puts the worker in the
  /// summary; a client that did see one reads it as an unknown type and carries on.
  @Test func aWorkerEventIsToleratedAsUnknown() throws {
    let lines = try Self.fixtureLines().filter { $0.isCatalog && $0.isOutbound }
      .compactMap { $0.wire as? [String: Any] }
      .filter { $0["type"] as? String == "worker" }
    #expect(!lines.isEmpty)
    for object in lines {
      #expect(MicaMessage(object: object) == .unknown(type: "worker"))
    }
  }

  @Test func catalogSpotChecks() throws {
    let messages = try Self.fixtureLines().filter { $0.isCatalog && $0.isOutbound }
      .compactMap { ($0.wire as? [String: Any]).flatMap(MicaMessage.init(object:)) }
    #expect(messages.contains(.hello(protocolVersion: 2, version: "1.40.0", features: [])))
    #expect(
      messages.contains(.hello(protocolVersion: 2, version: "1.41.0", features: ["some-addition"])))
    #expect(
      messages.filter {
        if case .hello(2, "1.41.0", let features, _) = $0 { features.isEmpty } else { false }
      }.count == 1, "the hello with `ui` decodes")
    #expect(
      messages.contains(
        .prompt(
          percent: 12, provider: "anthropic-opus",
          conversation: "ui-split")), "no `time` since 1.77.0: an empty one")
    #expect(messages.contains(.conversationChanged(id: "")))
    #expect(messages.contains(.conversationChanged(id: "ui-split")), "no stamp: an older MICA")
    #expect(
      messages.contains(.conversationChanged(id: "101010", stamp: "2026-10-17-101010+1100")))
    #expect(messages.contains(.answerDelta(text: "Done.\n\n| file ")))
    #expect(messages.contains(.historyDone(omitted: 412)))
    #expect(messages.contains(.conversationDivider(id: "093512", fresh: true)))
    #expect(messages.contains(.conversationDivider(id: "tabs", fresh: false)))
    #expect(
      messages.contains(
        .toolBanner(
          name: "EDIT FILE", args: "src/main.rs", attention: .plain, tool: "edit-file",
          arguments: [
            "path": .string("src/main.rs"), "old_string": .string("fn old"),
            "new_string": .string("fn new"), "expected_sha": .string("3f2a9c1b7d4e"),
          ])))
    #expect(
      messages.contains(
        .toolResult(
          tool: "edit-file", ok: true,
          summary: "edited src/main.rs: 1 replacement, now 40 lines, sha=8b1d0e6c2a95")))
    #expect(messages.contains(.toolResult(tool: "run-shell", ok: false, summary: "exit code 101")))
    #expect(messages.contains(.providerChanged(name: "anthropic-opus")))
    #expect(
      messages.contains(.approvalDeclined(command: "run-shell-unsandboxed: brew upgrade")))
    #expect(
      messages.contains(
        .usage(
          MicaUsage(
            input: 1234, cacheRead: 40, cacheCreated: 12, cached: 56, output: 789, reasoning: 101,
            latencyMS: 2468, ttftMS: 412))))
    #expect(
      messages.contains(
        .notice(text: "[interrupted]", voice: .plain, blankAfter: true, separate: false)),
      "separate omitted means false")
    #expect(
      messages.contains(
        .toolBanner(name: "RUN SHELL", args: "cargo test\ncargo clippy", attention: .stop)))
    #expect(messages.contains(.shell(command: "git log --oneline -3", shared: true, cwd: ".")))
    #expect(messages.contains(.openFile(path: "docs/images/concepts.svg")))
    #expect(
      messages.contains(.openFile(path: "docs/images/concepts.svg", window: true)),
      "window true asks for a window of its own (112413)")
    #expect(
      messages.contains(
        .usageLimits(
          MicaUsageLimits(
            source: MicaUsageLimits.claudeSubscription,
            observedAt: Date(timeIntervalSince1970: 1_794_390_000), status: "allowed",
            resetsAt: Date(timeIntervalSince1970: 1_794_402_600), limitingWindow: "five_hour",
            windows: [
              .init(
                name: "five_hour", utilization: 0.24,
                resetsAt: Date(timeIntervalSince1970: 1_794_402_600), status: "allowed"),
              .init(
                name: "seven_day", utilization: 0.17,
                resetsAt: Date(timeIntervalSince1970: 1_794_535_200), status: "allowed"),
            ],
            overage: .init(
              status: "allowed", inUse: false, resetsAt: Date(timeIntervalSince1970: 1_796_083_200))
          ))))
    #expect(
      messages.contains(
        .usageLimits(
          MicaUsageLimits(
            source: MicaUsageLimits.claudeSubscription,
            observedAt: Date(timeIntervalSince1970: 1_794_390_000), status: "allowed_warning",
            resetsAt: Date(timeIntervalSince1970: 1_794_402_600), limitingWindow: "five_hour"))),
      "no windows: the top-level figures alone")
  }

  /// The harness's shells' lines (fx-microprotocol 1.95.0, the folder terminal's): between
  /// MICA and a harness that runs its shells, never MACS's.
  static let harnessShellTypes: Set<String> = [
    "shell-run", "shell-wait", "shell-interrupt", "shell-result", "shell-refused",
    // the scheduled prompts (fx-microprotocol 7.20.0): MICA's requests and the harness's
    // answers; MACS reads the `scheduled-prompts` list from the harness (MacroHarness)
    "prompt-schedule", "prompt-cancel", "prompt-scheduled", "prompt-cancelled", "prompt-refused",
    "scheduled-prompts",
    // MICA's request to the macro harness and its answer (fx-microprotocol 8.23.0,
    // `docs/agent-command.md`): no client sees either
    "agent-command", "agent-command-result",
    // MICA's frame to maha when its reminders change (fx-microprotocol 8.11.0)
    "reminders-changed",
    // MICA's cold-start preparation and its answer (fx-microprotocol 8.35.0): between MICA and
    // its harness
    "prepare-cold", "prepare-cold-result",
    // MICA's frames to its container (`docs/mcp-client.md`, `docs/switch-requested.md`), the
    // container's token answer, and the harness's own event line (`docs/harness-event.md`):
    // none is MACS's
    "mcp-token-wanted", "mcp-login", "mcp-logout", "mcp-token", "switch-requested",
    "harness-event",
    // MICA's red-alert request to the macro harness (fx-microprotocol catalog); the harness
    // answers `red-alert-answer`, and MACS reads both through MacroHarness
    "red-alert",
    // the shells that were running at a relaunch (fx-microprotocol 8.4.0): the harness's list
    "shells-resumed",
    // the agent lines (`start-agent`, `list-agents` and the harness's answers): between MICA
    // and a harness that starts agents, never MACS's
    "start-agent", "list-agents", "agent-started", "start-refused", "agents",
    // between MICA and its harness too: the progress (the harness puts it in the summary), the
    // rename request and its answer, and the urgent-mail line (a harness writes it)
    "agent-progress", "rename-agent", "agent-renamed", "urgent-mail",
    // the workers (fx-microprotocol 6.13.0, `docs/workers.md`): the `worker` event, scheduling
    // and its answers, the due prompt, and `harness-workers`; MACS no longer decodes any of
    // these (only shells are workers now, and they come in the summary's `shells`)
    "worker", "worker-schedule", "worker-cancel", "worker-due", "worker-scheduled",
    "worker-cancelled", "worker-refused", "harness-workers",
    // the place (fx-microprotocol 6.14.0): the harness asks MICA for it, and MICA answers in
    // its turn context (`[place: ...]`); MACS never sees it
    "place",
    // the pacer (fx-microprotocol 6.16.0, `docs/pacing.md`): the harness's `pacing` event and a
    // client's `pacing-set`, and a MICA's `pacing-set` and its `pacing-answer` (MACS reads the
    // pacing from the harness's own messages, in MacroHarness)
    "pacing", "pacing-set", "pacing-answer",
    // the agent stop (fx-microprotocol 7.1.0, `docs/agent-stop.md`): MICA's requests (with a
    // `req`) and their answer; a client's form has no `req` and is a `HarnessRequest` case
    "stop-after-turn", "carry-on", "stop-answer",
    // the emergency provider (fx-microprotocol `docs/emergency-provider.md`): a client's and a
    // MICA's `emergency-on` and `emergency-off`, a MICA's `emergency-result`, and the
    // harness's `claude-accounts` (MACS reads the first two and the last in MacroHarness, as
    // harness messages)
    "emergency-on", "emergency-off", "emergency-result", "claude-accounts",
  ]

  /// The catalog's inbound lines are exactly what MACS writes, less `eof`: that asks
  /// MICA to run a `$` line itself, unsandboxed, and MACS runs it instead (4 Nov). Less
  /// MICA's lines to the harness's shells too (`shell-run` and its answers), which only
  /// a harness writes; a `line` naming a shell (`$$ls` in shell 2) is MACS's, since v1.105.0.
  /// The view-events pass the view's frames on as they came: the fixture's own payloads.
  @Test func everyInboundLineIsOneMACSWrites() throws {
    let catalog = try Self.fixtureLines().filter { $0.isCatalog && !$0.isOutbound }
    let isEof = { (line: FixtureLine) in
      (line.wire as? [String: Any])?["type"] as? String == "eof"
    }
    #expect(catalog.contains(where: isEof))
    // the `editors` line (fx-microprotocol 1.84.0) belongs to an editor-capable harness,
    // which MACS isn't yet
    let inbound = catalog.filter {
      let object = $0.wire as? [String: Any]
      let type = object?["type"] as? String ?? ""
      // a `line` with a `reminder` id and a `harness` with `fenced_links` are the harness's
      // own (a schedule's prompt; the fenced links), not what MACS writes
      let harnessOwn = object?["reminder"] != nil || object?["fenced_links"] != nil
      return !isEof($0) && type != "editors" && !harnessOwn
        && !Self.harnessShellTypes.contains(type)
    }
    // a view-event passes the view's frame on as it came: the fixture's own payloads
    let frames = try inbound.compactMap { line -> String? in
      guard let wire = line.wire as? [String: Any], wire["type"] as? String == "view-event",
        let payload = wire["payload"]
      else { return nil }
      return String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
    }
    #expect(frames.count == 8)
    let at = EditorContext.Position.init(line:column:)
    let ours: [MicaInput] = [
      .line("add a --provider flag to the CLI"), .line("first line\nsecond line"),
      .line(
        "make this uppercase",
        editorContext: EditorContext(
          path: "Sources/App/EditorViews.swift",
          selection: .init(from: at(42, 5), to: at(48, 20)), cursor: at(48, 20),
          text: "the selected text", alsoOpen: ["docs/README.md", "Package.swift"])),
      .line(
        "what does this function do?",
        editorContext: EditorContext(path: "src/editor.rs", cursor: at(120, 1), rev: 7)),
      .line(
        "tidy this section",
        editorContext: EditorContext(
          path: "docs/technical-design.md", selection: .init(from: at(10, 1), to: at(321, 1)),
          cursor: at(321, 1), truncatedLines: 312, alsoOpen: ["docs/README.md"])),
      .line("make the arrows thicker in this file", editorContext: .viewer(path: "docs/c1.svg")),
      .line(""),
      .line("$$git status"), .line("/provider glm"), .quit, .decision("y"),
      .decision("n: use the sandboxed fetch instead"), .decision("5"), .decision("r"),
      .answer("main, please\nand keep the history linear"),
      .shell(
        command: "git log --oneline -3",
        output: "9db0cd9 1.40.2\n243d182 tweaks\n31ca149 Merge pull request #9\n", code: 0),
      .shell(command: "cd fixtures", output: "", code: 0, cwd: "docs/fixtures"),
      .shell(command: "cd /tmp", output: "", code: 0, cwdOutside: "/private/tmp"),
      .interrupted, .interrupt, .replay(), .replay(tag: "isoscope-2"), .replayMore(before: 15),
      .replayMore(before: 15, count: 4, conversation: "2026-10-30-151200+1100", tag: "scroll-1"),
      .harness(features: [MicaHarnessFeature.viewer], version: "0.17.0"), .harness(features: []),
      .harness(features: [MicaHarnessFeature.viewer, "conversation-deleted"], version: "0.18.0"),
      .harness(
        features: [MicaHarnessFeature.viewer, "conversation-deleted", "editor"], version: "0.19.0"),
      .harness(
        features: [MicaHarnessFeature.viewer, MicaHarnessFeature.restartRequested],
        version: "0.22.0"),
    ] + frames.prefix(5).map { .viewEvent(frame: $0) } + [
      .fileMoved(from: "docs/notes.md", to: "archive/notes.md"),
      .line(
        "tighten this paragraph",
        editorContext: EditorContext(
          path: "docs/notes.md", selection: .init(from: at(2, 1), to: at(2, 16)),
          cursor: at(2, 16), text: "Hello, everyone", rev: 8)),
      .harness(
        features: [MicaHarnessFeature.viewer, "conversation-deleted", "editor", "shells"],
        version: "0.21.0"),
      .harness(
        features: [
          MicaHarnessFeature.viewer, "conversation-deleted", "editor", "shells", "shell-labels",
        ], version: "0.24.0"),
      .line("$$ls", shell: "2"),
    ] + frames.dropFirst(5).map { .viewEvent(frame: $0) } + [
      .harnessLine("check your macromail", origin: MicaOrigin.mail), .pause, .unpause,
      .decision("compact"),  // the cold-resume gate's choice, 6.6.0: the id as the answer
      .harness(
        features: [MicaHarnessFeature.viewer, "workers", "worker-approval"], version: "7.13.0"),
      .harness(
        features: [MicaHarnessFeature.viewer, "editor", "shells", "shell-labels", "resume-shells"],
        version: "0.30.0"),
      .harness(features: [MicaHarnessFeature.viewer, "switch-requested"], version: "0.26.0"),
      .harness(
        features: ["shells", "shell-labels", "resume-shells", "agent-shells"], version: "0.27.0"),
    ]
    let objects = inbound.compactMap { $0.wire as? [String: Any] }
    #expect(objects.count == ours.count)
    for (wire, input) in zip(objects, ours) {
      let written = try #require(
        try JSONSerialization.jsonObject(with: Data(input.wireLine.utf8)) as? [String: Any])
      #expect(NSDictionary(dictionary: written).isEqual(to: wire), "\(input)")
      if case .line(_, let context?, _) = input {
        #expect(
          EditorContext(object: wire["editor_context"] as? [String: Any]) == context,
          "the context decodes too")
      }
    }
    #expect(inbound.contains { $0.wire as? String == "interrupt" }, "the bare word, accepted too")
  }

  /// MICA's recorded session, replayed through the transcript: every outbound line
  /// applied, every inbound one what the transcript sends for the same action. The
  /// `shell` reply is the client's own run (MICA 1.58.0 runs no line itself): here the
  /// pane's part is played by hand, its run drawn as the pane draws it.
  @MainActor
  @Test func theRecordedSessionReplays() throws {
    let transcript = MicaTranscript()
    transcript.started()
    for line in try Self.fixtureLines() where !line.isCatalog {
      let object = try #require(line.wire as? [String: Any])
      if line.isOutbound {
        transcript.apply(.message(try #require(MicaMessage(object: object))))
      } else if object["type"] as? String == "quit" {
        #expect(transcript.gate == .prompt)
      } else if object["type"] as? String == "shell" {
        let command = try #require(object["command"] as? String)
        let output = try #require(object["output"] as? String)
        let code = try #require(object["code"] as? Int)
        guard case .shell(command, let shared, _) = transcript.gate else {
          Issue.record("a shell reply with no shell gate open: \(String(describing: transcript.gate))")
          continue
        }
        for message in [
          MicaMessage.shellStarted(command: command, shared: shared), .shellOutput(text: output),
          .shellDone(command: command, code: code),
        ] {
          transcript.apply(.message(message))
        }
        #expect(
          transcript.answerShell(
            output: output, code: code, cwd: object["cwd"] as? String,
            cwdOutside: object["cwd_outside"] as? String)
            == .shell(
              command: command, output: output, code: code, cwd: object["cwd"] as? String,
              cwdOutside: object["cwd_outside"] as? String))
      } else {
        let text = try #require(object["text"] as? String)
        #expect(transcript.submit(text) == .line(text))
      }
    }
    // The recording's own version (it moves with each MICA release): whatever its hello says.
    let hello = try #require(
      try Self.fixtureLines().first { !$0.isCatalog && $0.isOutbound }?.wire as? [String: Any])
    #expect(transcript.micaVersion == hello["version"] as? String)
    #expect(transcript.micaVersion?.isEmpty == false)
    #expect(
      transcript.features == ["editor-context", "pause", "unpause", "rename-agent", "stay-awake", "prepare-cold",
        "place", "harness-event", "agent-command-target", "mail-in-prompt",
      ],
      "the recording's hello names them; nothing checks the ones this client has no use for")
    #expect(transcript.acceptsUnpause)
    #expect(transcript.conversationID == "new-agent")
    #expect(transcript.provider == "fake")
    #expect(transcript.contextPercent == 3)
    #expect(transcript.gate == .prompt)
    #expect(transcript.activity == .idle)
    let contents = transcript.entries.map(\.content)
    #expect(
      contents.contains(.shell(command: "echo hello", shared: true, output: "hello\n", code: 0)))
    // Drawn once each: the submission from its live `entry` (the session line and turn
    // line hidden), never echoed too; the `$$` run from the client's own run, its
    // `entry` skipped as already shown.
    #expect(contents.filter { $0 == .submission("what did it print?") }.count == 1)
    #expect(contents.filter { if case .shell = $0 { true } else { false } }.count == 1)
    #expect(!contents.contains(.submission("$$echo hello")))
    #expect(contents.contains(.answer("It printed hello.")))
    #expect(contents.last == .notice("Bye", .harness))
    // Every notice the session sent is drawn, none merged or lost.
    let sentNotices = try Self.fixtureLines().filter { line in
      !line.isCatalog && line.isOutbound && (line.wire as? [String: Any])?["type"] as? String == "notice"
    }.count
    #expect(sentNotices > 0)
    #expect(contents.filter { if case .notice = $0 { true } else { false } }.count == sentNotices)
    #expect(!contents.contains(.historyEnd), "an empty replay draws no divider")
  }

  @Test func aPromptHasNoTimeNow() {
    #expect(
      MicaMessage(line: #"{"type":"prompt","percent":1,"provider":"p","conversation":"c"}"#)
        == .prompt(percent: 1, provider: "p", conversation: "c"))
    #expect(
      MicaMessage(line: #"{"type":"prompt","percent":1,"provider":"p","conversation":"c","time":"t"}"#)
        == .prompt(percent: 1, provider: "p", conversation: "c"), "time is ignored")
  }

  /// fx-microprotocol 1.62.0 and 1.65.0: the working directory, read leniently.
  @Test func theWorkingDirectoryDecodes() {
    #expect(MicaMessage(line: #"{"type":"cwd-changed","cwd":"docs/fixtures"}"#) == .cwdChanged(cwd: "docs/fixtures"))
    #expect(MicaMessage(line: #"{"type":"cwd-changed","cwd":"../up"}"#) == .cwdChanged(cwd: "../up"), "stored as received")
    #expect(MicaMessage(line: #"{"type":"cwd-changed"}"#) == .unknown(type: "cwd-changed"))
    #expect(
      MicaMessage(line: #"{"type":"shell","command":"ls","shared":false,"cwd":"docs"}"#)
        == .shell(command: "ls", shared: false, cwd: "docs"))
    #expect(
      MicaMessage(line: #"{"type":"shell","command":"ls","shared":false}"#)
        == .unknown(type: "shell"), "no cwd: not a current MICA line")
  }

  @Test func aShellReplyWithoutADirectoryIsUnchanged() {
    #expect(
      MicaInput.shell(command: "ls", output: "", code: 0).wireLine
        == #"{"code":0,"command":"ls","output":"","type":"shell"}"#)
    #expect(
      MicaInput.shell(command: "ls", output: "", code: 0, cwd: "docs").wireLine
        == #"{"code":0,"command":"ls","cwd":"docs","output":"","type":"shell"}"#)
  }

  @Test func theShellGateDecodes() {
    #expect(
      MicaMessage(line: #"{"type":"shell","command":"git status","shared":false,"cwd":"."}"#)
        == .shell(command: "git status", shared: false, cwd: "."))
    #expect(MicaMessage.shell(command: "git status", shared: false, cwd: ".").isGateRequest)
    #expect(
      MicaMessage(line: #"{"type":"shell"}"#) == .unknown(type: "shell"),
      "a known type missing its fields is still skipped")
  }

  @Test func protocolTwoAdditionsDecode() {
    #expect(
      MicaMessage(line: #"{"type":"answer-delta","text":"Do"}"#) == .answerDelta(text: "Do"))
    #expect(
      MicaMessage(line: #"{"type":"provider-changed","name":"glm"}"#)
        == .providerChanged(name: "glm"))
    #expect(
      MicaMessage(line: #"{"type":"approval-declined","command":"x"}"#)
        == .approvalDeclined(command: "x"))
    #expect(
      MicaMessage(line: #"{"type":"tool-result","tool":"t","ok":false,"summary":"s"}"#)
        == .toolResult(tool: "t", ok: false, summary: "s"))
  }

  @Test func protocolTwoAdditionsMissingFieldsAreSkipped() {
    for type in ["answer-delta", "provider-changed", "approval-declined", "tool-result"] {
      #expect(MicaMessage(line: #"{"type":"\#(type)"}"#) == .unknown(type: type))
    }
    #expect(
      MicaMessage(line: #"{"type":"tool-result","tool":"t","ok":1,"summary":"s"}"#)
        == .unknown(type: "tool-result"), "ok must be a boolean")
  }

  @Test func usageTakesWhatTheProviderReported() {
    #expect(
      MicaMessage(line: #"{"type":"usage","input":100,"output":5,"latency_ms":2}"#)
        == .usage(MicaUsage(input: 100, output: 5, latencyMS: 2)))
    #expect(MicaMessage(line: #"{"type":"usage"}"#) == .usage(MicaUsage()))
  }

  @Test func aToolBannerWithoutTheCallKeepsItsDefaults() {
    #expect(
      MicaMessage(line: #"{"type":"tool-banner","name":"N","args":"a","attention":"warn"}"#)
        == .toolBanner(name: "N", args: "a", attention: .warn, tool: "", arguments: nil))
    #expect(
      MicaMessage(
        line: #"{"type":"tool-banner","name":"N","args":"","attention":"plain","tool":"t","arguments":{"n":2,"f":[true]}}"#)
        == .toolBanner(
          name: "N", args: "", attention: .plain, tool: "t",
          arguments: ["n": .number(2), "f": .array([.bool(true)])]))
  }

  @Test func theSandboxedFlagDecodesOnABannerAndARecordedCall() throws {
    for flag in [true, false] {
      #expect(
        MicaMessage(
          line: #"{"type":"tool-banner","name":"N","args":"","attention":"plain","sandboxed":\#(flag)}"#)
          == .toolBanner(name: "N", args: "", attention: .plain, sandboxed: flag))
      let entry = try #require(
        MicaRecordEntry(object: [
          "kind": "tool_call", "seq": 1, "at": "", "call_id": "c", "tool": "t",
          "arguments": [String: Any](), "sandboxed": flag,
        ]))
      #expect(entry.sandboxed == flag)
    }
    let older = try #require(
      MicaRecordEntry(object: [
        "kind": "tool_call", "seq": 1, "at": "", "call_id": "c", "tool": "t",
        "arguments": [String: Any](),
      ]))
    #expect(older.sandboxed == nil)
  }

  @Test func aHelloWithUISettingsDecodesAsAnyHello() {
    #expect(
      MicaMessage(line: #"{"type":"hello","protocol":2,"version":"1.57.0","ui":{"x":1}}"#)
        == .hello(protocolVersion: 2, version: "1.57.0", features: [], ui: MicaHelloUI()),
      "an unknown ui setting is skipped; the hello still decodes")
  }

  @Test func theShellGateReplyCarriesTheRun() {
    #expect(
      MicaInput.shell(command: "ls", output: "a\n", code: 130).wireLine
        == #"{"code":130,"command":"ls","output":"a\n","type":"shell"}"#)
  }

  @Test(arguments: [
    "", "plain text", "[1, 2]", #"{"text": "no type"}"#, #"{"type": 3}"#, "{broken",
  ])
  func nonProtocolLinesAreNil(line: String) {
    #expect(MicaMessage(line: line) == nil)
  }

  @Test func aKnownTypeWithoutItsFieldsIsSkippedNotFatal() {
    #expect(MicaMessage(line: #"{"type":"answer"}"#) == .unknown(type: "answer"))
    #expect(MicaMessage(line: #"{"type":"title","activity":"dancing"}"#) == .unknown(type: "title"))
  }

  @Test func unknownEnumValuesFallBackGently() {
    #expect(
      MicaMessage(line: #"{"type":"tool-banner","name":"x","args":"","attention":"glow"}"#)
        == .toolBanner(name: "x", args: "", attention: .plain))
    #expect(
      MicaMessage(line: #"{"type":"notice","text":"t","voice":"shout","blank_after":false}"#)
        == .notice(text: "t", voice: .plain, blankAfter: false, separate: false))
  }

  @Test func aNoticeCarriesItsStatedSeverity() throws {
    let notices = try Self.fixtureLines().filter(\.isOutbound).compactMap { line -> (String, MicaSeverity?)? in
      guard case .notice(let text, _, _, _, let severity, _)? =
        (line.wire as? [String: Any]).flatMap(MicaMessage.init(object:))
      else { return nil }
      return (text, severity)
    }
    #expect(notices.contains { $0.0 == "[WARNING: careful]" && $0.1 == .warning })
    #expect(notices.contains { $0.0 == "[ERROR: unknown command '/nope']" && $0.1 == .error })
    #expect(
      MicaMessage(line: #"{"type":"notice","text":"t","voice":"plain","blank_after":false}"#)
        == .notice(text: "t", voice: .plain, blankAfter: false, separate: false, severity: nil),
      "absent: not stated")
    #expect(
      MicaMessage(line: #"{"type":"notice","text":"t","voice":"plain","blank_after":false,"severity":"dire"}"#)
        == .notice(text: "t", voice: .plain, blankAfter: false, separate: false, severity: .info),
      "unknown reads as info")
  }

  @Test func anActivityEventCarriesItsNarrationMark() throws {
    let events = try Self.fixtureLines().filter(\.isOutbound).compactMap { line -> (String, Bool)? in
      guard case .activityEvent(let text, let narration, _)? =
        (line.wire as? [String: Any]).flatMap(MicaMessage.init(object:))
      else { return nil }
      return (text, narration)
    }
    #expect(events.contains { $0.0 == "runs: cargo test" && $0.1 })
    #expect(
      MicaMessage(line: #"{"type":"activity-event","text":"AI: hi"}"#)
        == .activityEvent(text: "AI: hi", narration: false),
      "omitted: not narration")
  }

  @Test func booleansAndNumbersAreNotConfused() {
    #expect(
      MicaMessage(line: #"{"type":"shell-done","command":"x","code":0}"#)
        == .unknown(type: "shell-done"), "retired: MICA doesn't send it")
  }

  @Test func gateRequestsAreMarked() {
    #expect(MicaMessage.reply(request: "q").isGateRequest)
    #expect(!MicaMessage.answer(text: "a").isGateRequest)
  }

  @Test func repliesAreWrittenAsMICAReadsThem() {
    #expect(MicaInput.line("hi \"there\"").wireLine == #"{"text":"hi \"there\"","type":"line"}"#)
    #expect(MicaInput.quit.wireLine == #"{"type":"quit"}"#)
    #expect(MicaInput.decision("y: ok").wireLine == #"{"answer":"y: ok","type":"decision"}"#)
    #expect(
      MicaInput.answer("main\nplease").wireLine == #"{"text":"main\nplease","type":"answer"}"#)
    #expect(MicaInput.interrupted.wireLine == #"{"type":"interrupted"}"#)
    #expect(MicaInput.interrupt.wireLine == #"{"type":"interrupt"}"#)
  }
}

struct LineFramerTests {
  @Test func linesSplitAcrossChunksJoin() {
    var framer = LineFramer()
    #expect(framer.append(Data("{\"a\"".utf8)).isEmpty)
    #expect(framer.append(Data(":1}\n{\"b\":2}\r\n{\"c\"".utf8)) == [#"{"a":1}"#, #"{"b":2}"#])
    #expect(framer.finish() == #"{"c""#)
    #expect(framer.finish() == nil)
  }

  @Test func aMultibyteCharacterSplitAcrossChunksSurvives() {
    var framer = LineFramer()
    let bytes = Array("☃ ok\n".utf8)
    #expect(framer.append(Data(bytes[0..<2])).isEmpty)
    #expect(framer.append(Data(bytes[2...])) == ["☃ ok"])
  }

  @Test func emptyLinesAreLines() {
    var framer = LineFramer()
    #expect(framer.append(Data("\n\nx\n".utf8)) == ["", "", "x"])
  }
}

struct ANSITests {
  @Test func escapesAndReadlineMarkersGo() {
    #expect(ANSI.stripped("\u{1}\u{1B}[1;38;5;83m\u{2}green\u{1}\u{1B}[0m\u{2} ok") == "green ok")
    #expect(ANSI.stripped("\u{1B}]0;title\u{7}after") == "after")
    #expect(ANSI.stripped("plain") == "plain")
  }
}
