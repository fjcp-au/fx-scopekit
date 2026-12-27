import Foundation
import MacroHarness
import Testing

/// The wire as fx-macroharness `docs/protocol.md` writes it: every example line there
/// decodes, and requests are written as the harness reads them.
struct WireTests {
  private func object(_ line: String) throws -> NSDictionary {
    let parsed = try JSONSerialization.jsonObject(with: Data(line.utf8))
    return try #require(parsed as? NSDictionary)
  }

  @Test func requestsAreWrittenAsTheHarnessReadsThem() throws {
    #expect(HarnessRequest.list.wireLine(req: "r1") == #"{"req":"r1","type":"list"}"#)
    #expect(HarnessRequest.ping.wireLine(req: nil) == #"{"type":"ping"}"#)
    #expect(
      try object(
        HarnessRequest.start(
          kind: "agent", location: "microagent/fx-microharness",
          payload: #"{"conversation":"ui-split","core":"claude"}"#
        ).wireLine(req: "2"))
        == object(
          #"{"type":"start","req":"2","kind":"agent","location":"microagent/fx-microharness","payload":{"conversation":"ui-split","core":"claude"}}"#
        ))
    #expect(
      HarnessRequest.start(kind: "agent", location: "ms").wireLine(req: "1")
        == #"{"kind":"agent","location":"ms","req":"1","type":"start"}"#,
      "no payload: none written")
    for (request, type) in [
      (HarnessRequest.attach(session: "s1"), "attach"), (.detach(session: "s1"), "detach"),
      (.stop(session: "s1"), "stop"),
    ] {
      #expect(request.wireLine(req: "3") == #"{"req":"3","session":"s1","type":"\#(type)"}"#)
      #expect(request.session == "s1")
    }
    #expect(
      try object(
        HarnessRequest.input(session: "s1", payload: #"{"type":"line","text":"hello"}"#)
          .wireLine(req: nil))
        == object(#"{"type":"input","session":"s1","payload":{"type":"line","text":"hello"}}"#))
    #expect(
      try object(HarnessRequest.input(session: "s1", payload: #""interrupt""#).wireLine(req: nil))
        == object(#"{"type":"input","session":"s1","payload":"interrupt"}"#),
      "the bare word goes as a JSON string")
    #expect(
      try object(HarnessRequest.input(session: "s1", payload: "not json").wireLine(req: nil))
        == object(#"{"type":"input","session":"s1","payload":"not json"}"#),
      "text that isn't JSON still makes a valid line")
    #expect(
      HarnessRequest.share(port: 8123, token: "tok").wireLine(req: "r8")
        == #"{"port":8123,"req":"r8","token":"tok","type":"share"}"#)
    #expect(
      HarnessRequest.share(port: nil, token: "tok").wireLine(req: nil) == #"{"token":"tok","type":"share"}"#,
      "no port: the system picks one")
    #expect(HarnessRequest.unshare.wireLine(req: "r9") == #"{"req":"r9","type":"unshare"}"#)
    #expect(
      HarnessRequest.microspaces.wireLine(req: "r10") == #"{"req":"r10","type":"microspaces"}"#)
    #expect(HarnessRequest.microspaces.session == nil)
  }

  @Test func phoneNotificationRequestsAreWrittenAsTheDocsShowThem() throws {
    #expect(
      try object(
        HarnessRequest.pushRegister(token: "a1b2c3", environment: "sandbox").wireLine(req: "p"))
        == object(#"{"type":"push-register","req":"p","token":"a1b2c3","environment":"sandbox"}"#))
    #expect(
      try object(HarnessRequest.pushUnregister(token: "a1b2c3").wireLine(req: "u"))
        == object(#"{"type":"push-unregister","req":"u","token":"a1b2c3"}"#))
    #expect(
      HarnessRequest.focus(session: "s3").wireLine(req: "f")
        == #"{"req":"f","session":"s3","type":"focus"}"#)
    #expect(
      HarnessRequest.focus(session: nil).wireLine(req: "f") == #"{"req":"f","type":"focus"}"#,
      "none: no session written")
    #expect(HarnessRequest.focus(session: "s3").session == "s3")
    #expect(HarnessRequest.pushRegister(token: "a", environment: "production").session == nil)
  }

  @Test func phoneNotificationRepliesDecode() {
    let lines: [(String, HarnessMessage)] = [
      (#"{"type":"push-registered","req":"p"}"#, .pushRegistered(req: "p")),
      (#"{"type":"push-unregistered","req":"u"}"#, .pushUnregistered(req: "u")),
      (#"{"type":"focused","req":"f","session":"s3"}"#, .focused(req: "f", session: "s3")),
      (#"{"type":"focused","req":"f"}"#, .focused(req: "f", session: nil)),
    ]
    for (line, message) in lines {
      #expect(HarnessMessage(line: line) == message, "\(line)")
      #expect(HarnessMessage(line: line)?.req != nil, "a reply: matched to its request")
      #expect(HarnessMessage(line: line)?.session == nil, "no session's own traffic")
    }
  }

  @Test func aSummarySaysWhenItsOnScreen() {
    let on = HarnessMessage(
      line: #"{"type":"session-updated","session":"s1","summary":{"state":"approval","on-screen":true}}"#)
    #expect(on == .sessionUpdated(session: "s1", summary: .init(state: "approval", onScreen: true)))
    let off = HarnessMessage(
      line: #"{"type":"session-updated","session":"s1","summary":{"state":"approval"}}"#)
    #expect(off == .sessionUpdated(session: "s1", summary: .init(state: "approval")))
    #expect(HarnessSessionSummary(object: ["on-screen": "yes"]).onScreen == false, "wrong type: absent")
  }

  @Test func theDocsRepliesDecode() {
    let lines: [(String, HarnessMessage)] = [
      (
        #"{"type":"sessions","req":"r1","sessions":[{"session":"s1","kind":"agent","location":"ms","watchers":2,"pid":4242,"summary":{"state":"waiting","activity":"question","title":"tabs"}}]}"#,
        .sessions(
          req: "r1",
          sessions: [
            HarnessSessionInfo(
              session: "s1", kind: "agent", location: "ms", watchers: 2, pid: 4242,
              summary: HarnessSessionSummary(state: "waiting", activity: "question", title: "tabs"))
          ])
      ),
      (
        #"{"type":"started","req":"r2","session":"s1","kind":"agent","location":"ms","pid":4242}"#,
        .started(req: "r2", session: "s1", kind: "agent", location: "ms", pid: 4242)
      ),
      (
        #"{"type":"attached","req":"r3","session":"s1","kind":"agent","location":"ms"}"#,
        .attached(req: "r3", session: "s1", kind: "agent", location: "ms")
      ),
      (#"{"type":"detached","req":"r4","session":"s1"}"#, .detached(req: "r4", session: "s1")),
      (#"{"type":"stopped","req":"r5","session":"s1"}"#, .stopped(req: "r5", session: "s1")),
      (#"{"type":"pong","req":"r6"}"#, .pong(req: "r6")),
      (#"{"type":"shared","req":"r8","port":8123}"#, .shared(req: "r8", port: 8123)),
      (#"{"type":"unshared","req":"r9"}"#, .unshared(req: "r9")),
      (
        #"{"type":"microspaces","req":"r10","items":[{"location":".","name":"fx-agents"},{"location":"microagent/fx-microharness","name":"fx-microharness"}]}"#,
        .microspaces(
          req: "r10",
          items: [
            HarnessMicrospace(location: ".", name: "fx-agents"),
            HarnessMicrospace(location: "microagent/fx-microharness", name: "fx-microharness"),
          ])
      ),
      (
        #"{"type":"error","req":"r7","session":"s9","message":"no session s9"}"#,
        .error(req: "r7", session: "s9", message: "no session s9")
      ),
    ]
    for (line, message) in lines {
      #expect(HarnessMessage(line: line) == message, "\(line)")
      #expect(HarnessMessage(line: line)?.req != nil)
    }
  }

  @Test func theDocsBroadcastsDecode() {
    let lines: [(String, HarnessMessage)] = [
      (
        #"{"type":"hello","protocol":1,"version":"0.7.0","kinds":["agent","mover","terminal"],"root":"/Users/me/Development/fx-agents","client":1}"#,
        .hello(
          protocolVersion: 1, version: "0.7.0", kinds: ["agent", "mover", "terminal"],
          root: "/Users/me/Development/fx-agents", client: 1)
      ),
      (
        #"{"type":"hello","protocol":1,"version":"0.1.0","kinds":["agent"],"root":"/r"}"#,
        .unknown(type: "hello")  // no client: a harness before 0.7.0
      ),
      (
        #"{"type":"session-started","session":"s1","kind":"agent","location":"ms","summary":{"state":"running"}}"#,
        .sessionStarted(
          session: "s1", kind: "agent", location: "ms",
          summary: HarnessSessionSummary(state: "running"))
      ),
      (
        #"{"type":"session-started","session":"s1","kind":"agent","location":"ms"}"#,
        .sessionStarted(session: "s1", kind: "agent", location: "ms", summary: nil)
      ),
      (
        #"{"type":"session-updated","session":"s1","summary":{"state":"approval","activity":"approval","gate":"approve"}}"#,
        .sessionUpdated(
          session: "s1",
          summary: HarnessSessionSummary(state: "approval", activity: "approval", gate: "approve"))
      ),
      (
        #"{"type":"session-ending","session":"s1","reason":"stopped"}"#,
        .sessionEnding(session: "s1", reason: .stopped)
      ),
      (
        #"{"type":"session-ended","session":"s1","reason":"exited","code":0}"#,
        .sessionEnded(session: "s1", reason: .exited, code: 0)
      ),
      (
        #"{"type":"session-ended","session":"s1","reason":"exited"}"#,
        .sessionEnded(session: "s1", reason: .exited, code: nil)
      ),
      (
        #"{"type":"session-ended","session":"s2","reason":"last-watcher-left"}"#,
        .sessionEnded(session: "s2", reason: .lastWatcherLeft, code: nil)
      ),
      (
        #"{"type":"session-ending","session":"s1","reason":"conversation-deleted"}"#,
        .sessionEnding(session: "s1", reason: .conversationDeleted)
      ),
      (
        #"{"type":"session-ended","session":"s3","reason":"idle","code":0}"#,
        .sessionEnded(session: "s3", reason: .idle, code: 0)
      ),
      (
        #"{"type":"session-ended","session":"s2","reason":"evaporated"}"#,
        .sessionEnded(session: "s2", reason: .other("evaporated"), code: nil)
      ),
      (
        #"{"type":"event","session":"s1","payload":{"type":"title","activity":"idle"}}"#,
        .event(session: "s1", payload: #"{"activity":"idle","type":"title"}"#)
      ),
      (
        #"{"type":"diagnostic","session":"s1","text":"[a line of MICA's stderr]"}"#,
        .diagnostic(session: "s1", text: "[a line of MICA's stderr]")
      ),
      (
        #"{"type":"gate-resolved","session":"s1","gate":"approve"}"#,
        .gateResolved(session: "s1", gate: "approve")
      ),
    ]
    for (line, message) in lines {
      let decoded = HarnessMessage(line: line)
      if case .event(let session, let payload) = message,
        case .event(let decodedSession, let decodedPayload) = decoded
      {
        // Key order in the re-encoded payload is Foundation's: compare as JSON.
        #expect(session == decodedSession)
        #expect(
          (try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? NSDictionary)
            == (try? JSONSerialization.jsonObject(with: Data(decodedPayload.utf8)) as? NSDictionary))
      } else {
        #expect(decoded == message, "\(line)")
      }
      #expect(decoded?.req == nil)
    }
  }

  @Test func showWindowNamesTheViewerSession() {
    let shown = HarnessMessage(line: #"{"type":"show-window","session":"s45"}"#)
    #expect(shown == .showWindow(session: "s45"))
    #expect(shown?.session == "s45")
    #expect(shown?.req == nil)
    #expect(
      HarnessMessage(line: #"{"type":"show-window"}"#) == .unknown(type: "show-window"),
      "no session, nothing to show")
  }

  @Test func aDeletedConversationIsAnEndReasonOfItsOwn() {
    #expect(HarnessEndReason(wire: "conversation-deleted").isConversationDeleted)
    #expect(!HarnessEndReason.exited.isConversationDeleted)
    #expect(!HarnessEndReason(wire: "evaporated").isConversationDeleted)
  }

  @Test func anEventPayloadKeepsItsTextIntact() throws {
    let line =
      #"{"type":"event","session":"s1","payload":{"type":"answer","text":"a/b \"quoted\" é\nnext"}}"#
    guard case .event(_, let payload) = try #require(HarnessMessage(line: line)) else {
      Issue.record("not an event")
      return
    }
    let object = try #require(
      try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any])
    #expect(object["text"] as? String == "a/b \"quoted\" é\nnext")
  }

  @Test func unknownAndBrokenLines() {
    #expect(HarnessMessage(line: #"{"type":"teleported","session":"s1"}"#) == .unknown(type: "teleported"))
    #expect(HarnessMessage(line: #"{"type":"started"}"#) == .unknown(type: "started"), "no session")
    #expect(HarnessMessage(line: #"{"type":"hello","protocol":true,"version":"x"}"#) == .unknown(type: "hello"))
    #expect(HarnessMessage(line: "not json") == nil)
    #expect(HarnessMessage(line: #"{"no":"type"}"#) == nil)
    #expect(HarnessMessage(line: #"["type"]"#) == nil)
  }

  @Test func summariesReadEveryKindAndSkipWhatTheyDontKnow() throws {
    let terminal = try #require(
      HarnessMessage(
        line:
          #"{"type":"session-updated","session":"t1","summary":{"rows":24,"cols":80,"controller":3,"cwd":"/Users/me/home","sparkle":true}}"#
      ))
    #expect(
      terminal
        == .sessionUpdated(
          session: "t1",
          summary: HarnessSessionSummary(cwd: "/Users/me/home", rows: 24, cols: 80, controller: 3)))
    #expect(terminal.session == "t1")
    #expect(terminal.req == nil)
    let uncontrolled = HarnessMessage(
      line: #"{"type":"session-updated","session":"t1","summary":{"rows":24,"cols":80,"controller":null}}"#)
    #expect(
      uncontrolled
        == .sessionUpdated(session: "t1", summary: HarnessSessionSummary(rows: 24, cols: 80)),
      "null: no one controls the size")
    #expect(
      HarnessMessage(line: #"{"type":"session-updated","session":"m1","summary":{"held":2}}"#)
        == .sessionUpdated(session: "m1", summary: HarnessSessionSummary(held: 2)))
    // A viewer's: the file and whether it can be shown.
    #expect(
      HarnessMessage(
        line:
          #"{"type":"session-started","session":"v1","kind":"viewer","location":"ms/docs","summary":{"path":"docs/a.svg","microspace":"ms","state":"ok"}}"#
      )
        == .sessionStarted(
          session: "v1", kind: HarnessKind.viewer, location: "ms/docs",
          summary: HarnessSessionSummary(state: "ok", path: "docs/a.svg", microspace: "ms")))
    let full = HarnessSessionSummary(
      object: [
        "state": "running", "activity": "working", "title": "tabs", "conversation": "2026-11-07-1",
        "provider": "anthropic", "cwd": "src", "gate": "prompt",
      ])
    #expect(
      full
        == HarnessSessionSummary(
          state: "running", activity: "working", gate: "prompt", title: "tabs",
          conversation: "2026-11-07-1", provider: "anthropic", cwd: "src"))
    #expect(
      HarnessSessionSummary(object: ["state": 1, "rows": true, "held": true]) == HarnessSessionSummary(),
      "a field of the wrong type reads as absent")
    #expect(HarnessSessionSummary(state: "waiting").needsAttention)
    #expect(HarnessSessionSummary(state: "approval").needsAttention)
    #expect(!HarnessSessionSummary(state: "running", activity: "idle").needsAttention)
    #expect(!HarnessSessionSummary(state: "idle", activity: "idle").needsAttention)
    #expect(!HarnessSessionSummary(state: "working", activity: "working").needsAttention)
    #expect(!HarnessSessionSummary(state: "paused", activity: "away").needsAttention)
  }

  @Test func mailWaitingAndTheQueue() throws {
    let lines: [(String, HarnessMessage)] = [
      (
        #"{"type":"mail-waiting","microspace":"ms","conversation":"2026-11-07-152536+1100-tabs","count":2,"reason":"held-elsewhere"}"#,
        .mailWaiting(
          microspace: "ms", conversation: "2026-11-07-152536+1100-tabs", count: 2,
          reason: .heldElsewhere)
      ),
      (
        #"{"type":"mail-waiting","microspace":"ms","count":1,"reason":"no-agent"}"#,
        .mailWaiting(microspace: "ms", conversation: nil, count: 1, reason: .noAgent)
      ),
      (
        #"{"type":"mail-waiting","microspace":"ms","conversation":"c","count":1,"reason":"stopped"}"#,
        .mailWaiting(microspace: "ms", conversation: "c", count: 1, reason: .stopped)
      ),
      (
        #"{"type":"mail-waiting","microspace":"ms","count":1,"reason":"on-holiday"}"#,
        .mailWaiting(microspace: "ms", conversation: nil, count: 1, reason: .other("on-holiday"))
      ),
      (
        #"{"type":"mail-cleared","microspace":"ms","conversation":"2026-11-07-152536+1100-tabs"}"#,
        .mailCleared(microspace: "ms", conversation: "2026-11-07-152536+1100-tabs")
      ),
      (#"{"type":"mail-cleared","microspace":"ms"}"#, .mailCleared(microspace: "ms", conversation: nil)),
      (#"{"type":"mail-waiting","microspace":"ms","reason":"stopped"}"#, .unknown(type: "mail-waiting")),
      (#"{"type":"mail-cleared"}"#, .unknown(type: "mail-cleared")),
    ]
    for (line, message) in lines {
      #expect(HarnessMessage(line: line) == message, "\(line)")
      #expect(HarnessMessage(line: line)?.session == nil)
      #expect(HarnessMessage(line: line)?.req == nil)
    }
    let queued = try #require(
      HarnessMessage(
        line:
          #"{"type":"session-updated","session":"s1","summary":{"state":"working","activity":"working","mail":1,"queued":[{"id":"q1","source":"mail","text":"check your macromail"},{"id":"q2","text":"no source"},{"source":"mail","text":"no id"}]}}"#
      ))
    #expect(
      queued
        == .sessionUpdated(
          session: "s1",
          summary: HarnessSessionSummary(
            state: "working", activity: "working", mail: 1,
            queued: [
              HarnessQueuedLine(id: "q1", source: "mail", text: "check your macromail"),
            ])),
      "an entry without an id or a source is skipped")
    #expect(
      HarnessSessionSummary(object: ["state": "idle"]).queued.isEmpty
        && HarnessSessionSummary(object: ["state": "idle"]).mail == nil)
  }

  @Test func aQueuedLineCarriesItsEditorContextAndShell() throws {
    let context = #"{"kind":"viewer","path":"docs/c1.svg","rev":null}"#
    #expect(
      HarnessRequest.queue(
        session: "s1", text: "thicker", editorContext: context, shell: "2"
      ).wireLine(req: "r1")
        == #"{"editor_context":{"kind":"viewer","path":"docs/c1.svg","rev":null},"req":"r1","session":"s1","shell":"2","text":"thicker","type":"queue"}"#)
    #expect(
      HarnessRequest.queue(session: "s1", text: "$ ls", shell: "2").wireLine(req: "r2")
        == #"{"req":"r2","session":"s1","shell":"2","text":"$ ls","type":"queue"}"#)
    #expect(
      HarnessRequest.queue(session: "s1", text: "x").wireLine(req: "r3")
        == #"{"req":"r3","session":"s1","text":"x","type":"queue"}"#)
    #expect(HarnessRequest.queue(session: "s9", text: "x").session == "s9")
  }

  @Test func aQueuedLineSaysAppendOnlyWhenItDoes() {
    #expect(
      HarnessRequest.queue(session: "s1", text: "and tabs", append: true).wireLine(req: "r1")
        == #"{"append":true,"req":"r1","session":"s1","text":"and tabs","type":"queue"}"#)
    #expect(
      HarnessRequest.queue(session: "s1", text: "and tabs", append: false).wireLine(req: "r2")
        == HarnessRequest.queue(session: "s1", text: "and tabs").wireLine(req: "r2"))
    #expect(
      HarnessRequest.queue(session: "s1", text: "x", append: false).wireLine(req: "r3")
        == #"{"req":"r3","session":"s1","text":"x","type":"queue"}"#)
    #expect(HarnessRequest.queue(session: "s7", text: "x", append: true).session == "s7")
  }

  @Test func queueAndUnqueue() throws {
    #expect(
      HarnessRequest.queue(session: "s1", text: "and tabs").wireLine(req: "r11")
        == #"{"req":"r11","session":"s1","text":"and tabs","type":"queue"}"#)
    #expect(
      HarnessRequest.unqueue(session: "s1", id: "q2").wireLine(req: "r12")
        == #"{"id":"q2","req":"r12","session":"s1","type":"unqueue"}"#)
    #expect(HarnessRequest.queue(session: "s1", text: "x").session == "s1")
    #expect(HarnessRequest.unqueue(session: "s2", id: "q1").session == "s2")
    let queued = HarnessMessage(line: #"{"type":"queued","req":"r11","session":"s1","id":"q2"}"#)
    #expect(queued == .queued(req: "r11", session: "s1", id: "q2"))
    #expect(queued?.req == "r11" && queued?.session == "s1")
    let unqueued = HarnessMessage(
      line: #"{"type":"unqueued","req":"r12","session":"s1","id":"q2"}"#)
    #expect(unqueued == .unqueued(req: "r12", session: "s1", id: "q2"))
    #expect(unqueued?.req == "r12" && unqueued?.session == "s1")
    #expect(
      HarnessMessage(line: #"{"type":"queued","req":"r1","session":"s1"}"#)
        == .unknown(type: "queued"), "no id")
    let summary = HarnessSessionSummary(object: [
      "state": "working",
      "queued": [
        ["id": "q2", "source": "watcher", "client": 1, "text": "and tabs"],
        ["id": "q1", "source": "mail", "text": "check your macromail"],
      ],
    ])
    #expect(
      summary.queued == [
        HarnessQueuedLine(id: "q2", source: "watcher", client: 1, text: "and tabs"),
        HarnessQueuedLine(id: "q1", source: "mail", text: "check your macromail"),
      ])
    #expect(summary.queued.map(\.isWithdrawable) == [true, false])
  }

  @Test func updatesAndMicrospacesWithoutTheirFields() {
    #expect(
      HarnessMessage(line: #"{"type":"session-updated","session":"s1"}"#)
        == .unknown(type: "session-updated"), "no summary")
    #expect(
      HarnessMessage(line: #"{"type":"session-updated","summary":{}}"#)
        == .unknown(type: "session-updated"), "no session")
    #expect(
      HarnessMessage(
        line: #"{"type":"microspaces","items":[{"location":"a/b","name":"b"},{"name":"no location"},{"location":"c"}]}"#)
        == .microspaces(req: nil, items: [HarnessMicrospace(location: "a/b", name: "b")]),
      "an item without its location or name is skipped")
    #expect(HarnessMessage(line: #"{"type":"microspaces"}"#) == .unknown(type: "microspaces"))
    #expect(HarnessMicrospace(location: ".", name: "fx-agents").id == ".")
  }

  /// Each microspace's mail recipient (fx-macroharness 1.4.0): the stamp and whether it
  /// was nominated, in the `microspaces` reply and the `microspaces-changed` broadcast;
  /// absent (or from an older harness) is nil.
  @Test func aMicrospaceCarriesItsMailRecipient() {
    let items =
      #"[{"location":"microagent/fx-microharness","name":"fx-microharness","recipient":"2026-11-07-152536+1100","nominated":true},"#
      + #"{"location":"scopes/fx-macroscope","name":"fx-macroscope","recipient":"2026-11-07-212940+1100","nominated":false},"#
      + #"{"location":"docs","name":"docs"}]"#
    let expected = [
      HarnessMicrospace(
        location: "microagent/fx-microharness", name: "fx-microharness",
        recipient: "2026-11-07-152536+1100", nominated: true),
      HarnessMicrospace(
        location: "scopes/fx-macroscope", name: "fx-macroscope",
        recipient: "2026-11-07-212940+1100", nominated: false),
      HarnessMicrospace(location: "docs", name: "docs"),
    ]
    #expect(
      HarnessMessage(line: #"{"type":"microspaces","req":"m","items":"# + items + "}")
        == .microspaces(req: "m", items: expected))
    #expect(
      HarnessMessage(line: #"{"type":"microspaces-changed","items":"# + items + "}")
        == .microspacesChanged(items: expected))
    #expect(expected[2].recipient == nil && expected[2].nominated == nil)
  }

  /// An anonymous harness's folders (fx-macroharness 0.14.0, "Anonymous: no macrospace"):
  /// the requests, their replies and the broadcast, a plain folder marked.
  @Test func anonymousFoldersComeAndGo() {
    #expect(
      HarnessRequest.addFolder(path: "/Users/me/notes").wireLine(req: "a1")
        == #"{"path":"/Users/me/notes","req":"a1","type":"add-folder"}"#)
    #expect(
      HarnessRequest.removeFolder(location: "/Users/me/notes").wireLine(req: nil)
        == #"{"location":"/Users/me/notes","type":"remove-folder"}"#)
    #expect(HarnessRequest.addFolder(path: "/x").session == nil)
    let added = HarnessMessage(
      line: #"{"type":"folder-added","req":"a1","location":"/Users/me/notes"}"#)
    #expect(added == .folderAdded(req: "a1", location: "/Users/me/notes"))
    #expect(added?.req == "a1")
    #expect(
      HarnessMessage(line: #"{"type":"folder-removed","req":"r","location":"/x"}"#)
        == .folderRemoved(req: "r", location: "/x"))
    #expect(
      HarnessMessage(
        line:
          #"{"type":"microspaces-changed","items":[{"location":"/d/solo","name":"solo"},{"location":"/u/notes","name":"notes","plain":true}]}"#
      )
        == .microspacesChanged(items: [
          HarnessMicrospace(location: "/d/solo", name: "solo"),
          HarnessMicrospace(location: "/u/notes", name: "notes", plain: true),
        ]))
  }

  @Test func linesAreFramedWhole() {
    var framer = HarnessLineFramer()
    let e = Array("é".utf8)
    #expect(framer.append(Data("one\r\ntw".utf8 + [e[0]])) == ["one"])
    #expect(framer.append(Data([e[1]] + Array("o\n".utf8))) == ["twéo"])
    #expect(framer.append(Data("tail".utf8)) == [])
    #expect(framer.finish() == "tail")
    #expect(framer.finish() == nil)
  }

  // fx-macroharness 1.5.0, "Pausing": the docs' own lines.
  @Test func pausingRequestsAreWrittenAsTheDocsShowThem() throws {
    #expect(
      try object(HarnessRequest.label(session: "s3", paused: true).wireLine(req: "r19"))
        == object(#"{"type":"label","req":"r19","session":"s3","paused":true}"#))
    #expect(
      try object(HarnessRequest.label(session: "s3", paused: false).wireLine(req: "r"))
        == object(#"{"type":"label","req":"r","session":"s3","paused":false}"#))
    #expect(
      try object(HarnessRequest.pause(session: "s1").wireLine(req: "r20"))
        == object(#"{"type":"pause","req":"r20","session":"s1"}"#))
    #expect(HarnessRequest.label(session: "s3", paused: true).session == "s3")
    #expect(HarnessRequest.pause(session: "s1").session == "s1")
  }

  @Test func pausingRepliesDecode() {
    #expect(
      HarnessMessage(line: #"{"type":"labelled","req":"r19","session":"s3","paused":true}"#)
        == .labelled(req: "r19", session: "s3", paused: true))
    #expect(
      HarnessMessage(line: #"{"type":"labelled","req":"r","session":"s3","paused":false}"#)
        == .labelled(req: "r", session: "s3", paused: false))
    #expect(
      HarnessMessage(line: #"{"type":"pausing","req":"r20","session":"s1"}"#)
        == .pausing(req: "r20", session: "s1"))
    #expect(HarnessMessage(line: #"{"type":"pausing","req":"r20","session":"s1"}"#)?.req == "r20")
    #expect(
      HarnessMessage(line: #"{"type":"labelled","req":"r","session":"s3","paused":1}"#)
        == .unknown(type: "labelled"), "a number isn't a boolean")
  }

  /// "Answering from the notification" in fx-macroharness `docs/protocol.md`.
  @Test func anApprovalIsDecidedByItsAsk() throws {
    let approve = HarnessRequest.decide(session: "s3", ask: "1794481363814", decision: .approve)
    #expect(
      approve.wireLine(req: "d")
        == #"{"ask":"1794481363814","decision":"approve","req":"d","session":"s3","type":"decide"}"#)
    #expect(approve.session == "s3")
    #expect(
      HarnessRequest.decide(session: "s3", ask: "7", decision: .deny).wireLine(req: "d")
        == #"{"ask":"7","decision":"deny","req":"d","session":"s3","type":"decide"}"#)
    // The Chrome read pass (6.16.0): the wire word is `read-pass`, which MICA gets as `r`.
    #expect(
      HarnessRequest.decide(session: "s3", ask: "7", decision: .readPass).wireLine(req: "d")
        == #"{"ask":"7","decision":"read-pass","req":"d","session":"s3","type":"decide"}"#)
    #expect(
      HarnessMessage(
        line: #"{"type":"decided","req":"d","session":"s3","ask":"7","decision":"read-pass"}"#)
        == .decided(req: "d", session: "s3", ask: "7", decision: .readPass))
    // Approve for five minutes (6.26.0): the wire word is `five-minutes`, which MICA gets as `5`.
    #expect(
      HarnessRequest.decide(session: "s3", ask: "7", decision: .fiveMinutes).wireLine(req: "d")
        == #"{"ask":"7","decision":"five-minutes","req":"d","session":"s3","type":"decide"}"#)
    #expect(
      HarnessMessage(
        line: #"{"type":"decided","req":"d","session":"s3","ask":"7","decision":"five-minutes"}"#)
        == .decided(req: "d", session: "s3", ask: "7", decision: .fiveMinutes))
    #expect(
      HarnessDecideOutcome(
        replyLine: #"{"type":"decided","req":"d","session":"s3","ask":"7","decision":"five-minutes"}"#)
        == .decided(.fiveMinutes))
    let noPass = "the approval 7 opens no five-minute pass (a Chrome or read-pass approval): answer it another way"
    #expect(HarnessDecideRefusal(message: noPass) == .other(noPass), "its words are the harness's")
    #expect(HarnessDecideRefusal(message: noPass).words == noPass)
    let reply = HarnessMessage(
      line: #"{"type":"decided","req":"d","session":"s3","ask":"1794481363814","decision":"approve"}"#)
    #expect(reply == .decided(req: "d", session: "s3", ask: "1794481363814", decision: .approve))
    #expect(reply?.req == "d")
    #expect(reply?.session == "s3")
    #expect(
      HarnessMessage(line: #"{"type":"decided","req":"d","session":"s3","ask":"1","decision":"maybe"}"#)
        == .unknown(type: "decided"), "an unknown decision is skipped")
    #expect(
      HarnessMessage(
        line:
          #"{"type":"error","req":"d","session":"s3","message":"the approval 1 was already answered"}"#)
        == .error(
          req: "d", session: "s3", message: "the approval 1 was already answered"),
      "a refusal is the usual error")
  }

  @Test func aTopLevelUsageLimitsCarriesItsPayload() {
    let line = #"{"type":"usage-limits","source":"claude-subscription","observed_at":5}"#
    guard case .usageLimits(let payload)? = HarnessMessage(line: line) else {
      Issue.record("not decoded")
      return
    }
    #expect(payload.contains(#""source":"claude-subscription""#))
    #expect(HarnessMessage(line: line)?.session == nil, "account-wide: no session")
  }

  @Test func summariesCarryThePauseState() {
    let terminal = HarnessSessionSummary(object: [
      "rows": 24, "cols": 80, "paused": true, "running": false,
    ])
    #expect(terminal.paused == true)
    #expect(terminal.running == false)
    #expect(terminal.pausing == false)
    let agent = HarnessSessionSummary(object: ["state": "idle", "gate": "prompt", "pausing": true])
    #expect(agent.pausing == true)
    #expect(agent.paused == nil, "a terminal's field")
    let older = HarnessSessionSummary(object: ["rows": 24, "cols": 80])
    #expect(older.paused == nil, "an older harness: unknown")
    #expect(older.running == nil)
    #expect(HarnessSessionSummary(object: ["paused": "yes", "running": 1]).paused == nil)
    #expect(HarnessSessionSummary(object: ["running": 1]).running == nil, "wrong type: absent")
  }

  // fx-macroharness "File sessions" (fx-microprotocol 1.94.0): the docs' own lines.
  @Test func relinkIsWrittenAndAnsweredAsTheDocsShowThem() throws {
    let relink = HarnessRequest.relink(
      conversation: "2026-11-13-100000+1100", location: "ms", path: "docs/notes.md")
    #expect(
      try object(relink.wireLine(req: "r24"))
        == object(
          #"{"type":"relink","req":"r24","conversation":"2026-11-13-100000+1100","location":"ms","path":"docs/notes.md"}"#
        ))
    #expect(relink.session == nil, "about a conversation, not a session")
    let replacing = HarnessRequest.relink(
      conversation: "c", location: "ms", path: "a.md", replace: true)
    #expect(
      try object(replacing.wireLine(req: "r"))
        == object(
          #"{"type":"relink","req":"r","conversation":"c","location":"ms","path":"a.md","replace":true}"#
        ))
    let reply = HarnessMessage(
      line:
        #"{"type":"relinked","req":"r24","conversation":"2026-11-13-100000+1100","location":"ms","path":"docs/notes.md"}"#
    )
    #expect(
      reply
        == .relinked(
          req: "r24", conversation: "2026-11-13-100000+1100", location: "ms",
          path: "docs/notes.md"))
    #expect(reply?.req == "r24")
  }

  // fx-macroharness 1.110.0, "Re-pairing a moved file or folder": the docs' own lines.
  @Test func repairIsWrittenAndAnsweredAsTheDocsShowThem() throws {
    let repair = HarnessRequest.repair(conversation: "2026-11-13-100000+1100", location: "ms")
    #expect(
      try object(repair.wireLine(req: "r30"))
        == object(
          #"{"type":"repair","req":"r30","conversation":"2026-11-13-100000+1100","location":"ms"}"#
        ))
    #expect(repair.session == nil, "about a conversation, not a session")
    let reply = HarnessMessage(
      line:
        #"{"type":"relinked","req":"r30","conversation":"2026-11-13-100000+1100","location":"ms","path":"docs/notes-2.md"}"#
    )
    #expect(
      reply
        == .relinked(
          req: "r30", conversation: "2026-11-13-100000+1100", location: "ms",
          path: "docs/notes-2.md"))
  }

  // The switch design: `switching` with `replaced_by` is a replacement, not a restart.
  @Test func aSwitchHandsTheSessionOverToo() {
    let ending = #"{"type":"session-ending","session":"s1","reason":"switching","replaced_by":"s2"}"#
    let ended = #"{"type":"session-ended","session":"s1","reason":"switching","replaced_by":"s2","code":0}"#
    #expect(
      HarnessMessage(line: ending)
        == .sessionEnding(session: "s1", reason: .switching(replacedBy: "s2")))
    #expect(
      HarnessMessage(line: ended)
        == .sessionEnded(session: "s1", reason: .switching(replacedBy: "s2"), code: 0))
    let reason = HarnessEndReason.switching(replacedBy: "s2")
    #expect(reason.isReplaced && reason.isSwitching && !reason.isRestarting)
    #expect(reason.replacedBy == "s2")
    #expect(HarnessEndInfo(line: ending)?.replacedBy == "s2")
    let restart = HarnessEndReason.restarting(replacedBy: "s2")
    #expect(restart.isReplaced && restart.isRestarting && !restart.isSwitching)
    // No replacement named (a failed start): a switch, but nothing to follow.
    #expect(HarnessEndReason(wire: "switching").isSwitching)
    #expect(!HarnessEndReason.switching.isReplaced)
    #expect(!HarnessEndReason.switching.isRestarting)
    #expect(!HarnessEndReason.restarting.isSwitching)
    #expect(
      HarnessMessage(
        line: #"{"type":"session-ending","session":"s1","reason":"switching","replaced_by":""}"#)
        == .sessionEnding(session: "s1", reason: .switching))
    #expect(!HarnessEndReason.stopped.isReplaced)
  }

  // fx-macroharness 1.97.0, `restart-requested`: the relaunch's lines, in wire order.
  @Test func aRestartHandsTheSessionOverAsTheDocsShowIt() {
    let ending = #"{"type":"session-ending","session":"s1","reason":"restarting","replaced_by":"s2"}"#
    let ended = #"{"type":"session-ended","session":"s1","reason":"restarting","replaced_by":"s2","code":0}"#
    #expect(
      HarnessMessage(line: ending)
        == .sessionEnding(session: "s1", reason: .restarting(replacedBy: "s2")))
    #expect(
      HarnessMessage(line: ended)
        == .sessionEnded(session: "s1", reason: .restarting(replacedBy: "s2"), code: 0))
    // The decoded message carries the replacement, for a client that never sees the line.
    if case .sessionEnding(_, let reason) = HarnessMessage(line: ending) {
      #expect(reason.isRestarting)
      #expect(reason.replacedBy == "s2")
    } else {
      Issue.record("not a session-ending")
    }
    if case .sessionEnded(_, let reason, _) = HarnessMessage(line: ended) {
      #expect(reason.replacedBy == "s2")
    } else {
      Issue.record("not a session-ended")
    }
    #expect(HarnessEndReason(wire: "restarting").isRestarting)
    #expect(HarnessEndReason(wire: "restarting").replacedBy == nil)
    #expect(HarnessEndReason.stopped.replacedBy == nil)
    // An empty `replaced_by` is no replacement.
    #expect(
      HarnessMessage(
        line: #"{"type":"session-ending","session":"s1","reason":"restarting","replaced_by":""}"#)
        == .sessionEnding(session: "s1", reason: .restarting))
    // A replacement on any other reason is ignored.
    #expect(
      HarnessMessage(
        line: #"{"type":"session-ending","session":"s1","reason":"stopped","replaced_by":"s2"}"#)
        == .sessionEnding(session: "s1", reason: .stopped))
    #expect(!HarnessEndReason.stopped.isRestarting)
    #expect(HarnessEndInfo(line: ending)?.replacedBy == "s2")
    #expect(HarnessEndInfo(line: ended)?.replacedBy == "s2")
    // A failed relaunch: restarting, but no replacement.
    let failed = #"{"type":"session-ended","session":"s1","reason":"restarting"}"#
    #expect(HarnessMessage(line: failed) == .sessionEnded(session: "s1", reason: .restarting, code: nil))
    #expect(HarnessEndReason.restarting.isRestarting)
    #expect(HarnessEndInfo(line: failed)?.replacedBy == nil)
    #expect(HarnessEndInfo(line: failed) != nil)
    // Every other end has none; other lines are not ends.
    #expect(
      HarnessEndInfo(line: #"{"type":"session-ending","session":"s1","reason":"stopped"}"#)?.replacedBy
        == nil)
    #expect(HarnessEndInfo(line: #"{"type":"pong"}"#) == nil)
    // The unsolicited `attached`, with no `req`, decodes as usual.
    #expect(
      HarnessMessage(line: #"{"type":"attached","session":"s2","kind":"agent","location":"ms"}"#)
        == .attached(req: nil, session: "s2", kind: "agent", location: "ms"))
  }

  // fx-macroharness 1.96.0, "Deleting a conversation": the docs' own lines.
  @Test func deleteConversationIsWrittenAndAnsweredAsTheDocsShowThem() throws {
    let delete = HarnessRequest.deleteConversation(
      conversation: "2026-11-05-100000+1100-tabs", location: "ms")
    #expect(
      try object(delete.wireLine(req: "d1"))
        == object(
          #"{"type":"delete-conversation","req":"d1","location":"ms","conversation":"2026-11-05-100000+1100-tabs"}"#
        ))
    #expect(delete.session == nil, "about a conversation, not a session")
    // `conversation` may be a stamp or a unique prefix of a name or a stamp.
    #expect(
      try object(HarnessRequest.deleteConversation(conversation: "100000+1100-ta", location: "ms").wireLine(req: "d"))
        == object(#"{"type":"delete-conversation","req":"d","location":"ms","conversation":"100000+1100-ta"}"#))
    // The reply goes to the requester alone; no broadcast follows.
    let reply = HarnessMessage(
      line:
        #"{"type":"conversation-removed","req":"d1","location":"ms","conversation":"2026-11-05-100000+1100-tabs","mail_recipient_cleared":false}"#
    )
    #expect(
      reply
        == .conversationRemoved(
          req: "d1", location: "ms", conversation: "2026-11-05-100000+1100-tabs",
          mailRecipientCleared: false))
    #expect(reply?.req == "d1")
    #expect(reply?.session == nil)
  }

  @Test func aConversationRemovedCarriesWhereItWentInTheBin() {
    #expect(
      HarnessMessage(
        line: #"{"type":"conversation-removed","req":"d","location":"ms","conversation":"c","bin":"/Users/me/.Trash/c","mail_recipient_cleared":false}"#
      )
        == .conversationRemoved(
          req: "d", location: "ms", conversation: "c", mailRecipientCleared: false,
          bin: "/Users/me/.Trash/c"))
    #expect(
      HarnessMessage(
        line: #"{"type":"conversation-removed","req":"d","location":"ms","conversation":"c","mail_recipient_cleared":false}"#
      )
        == .conversationRemoved(
          req: "d", location: "ms", conversation: "c", mailRecipientCleared: false),
      "absent stays absent: removed for good, or an older MICA")
    #expect(
      HarnessMessage(
        line: #"{"type":"conversation-removed","req":"d","location":"ms","conversation":"c","bin":"","mail_recipient_cleared":false}"#
      )
        == .conversationRemoved(
          req: "d", location: "ms", conversation: "c", mailRecipientCleared: false),
      "an empty bin is none")
  }

  @Test func aConversationRemovedCarriesTheClearedRecipientMark() {
    #expect(
      HarnessMessage(
        line: #"{"type":"conversation-removed","req":"d2","location":"ms","conversation":"2026-11-05-100000+1100-tabs","mail_recipient_cleared":true}"#
      )
        == .conversationRemoved(
          req: "d2", location: "ms", conversation: "2026-11-05-100000+1100-tabs",
          mailRecipientCleared: true),
      "when true, microspaces-changed arrived first")
    // The mark is always sent.
    #expect(
      HarnessMessage(line: #"{"type":"conversation-removed","req":"d","location":"ms","conversation":"c"}"#)
        == .unknown(type: "conversation-removed"))
    // A reply without its location or conversation isn't decoded.
    #expect(
      HarnessMessage(line: #"{"type":"conversation-removed","req":"d","location":"ms"}"#)
        == .unknown(type: "conversation-removed"))
    #expect(
      HarnessMessage(line: #"{"type":"conversation-removed","req":"d","conversation":"c"}"#)
        == .unknown(type: "conversation-removed"))
    // A number for the mark is no boolean, so it is absent.
    #expect(
      HarnessMessage(
        line: #"{"type":"conversation-removed","req":"d","location":"ms","conversation":"c","mail_recipient_cleared":1}"#
      )
        == .unknown(type: "conversation-removed"))
  }

  @Test func anErrorKeepsItsReasonWhenThereIsOne() {
    #expect(
      HarnessMessage(
        line: #"{"type":"error","req":"r1","message":"has one","reason":"file-has-conversation"}"#)
        == .error(req: "r1", session: nil, message: "has one", reason: "file-has-conversation"))
    #expect(
      HarnessMessage(line: #"{"type":"error","req":"r1","message":"no"}"#)
        == .error(req: "r1", session: nil, message: "no", reason: nil))
    #expect(
      HarnessMessage(line: #"{"type":"error","req":"r1","message":"no"}"#)
        != .error(req: "r1", session: nil, message: "no", reason: "x"))
  }

  @Test func failuresAtDeletingAreTheGenericError() {
    let refused = HarnessMessage(
      line:
        #"{"type":"error","req":"d1","message":"conversation not deleted (locked): device busy"}"#
    )
    #expect(refused == .error(req: "d1", session: nil, message: "conversation not deleted (locked): device busy"))
    #expect(
      HarnessMessage(
        line:
          #"{"type":"error","req":"d1","session":"s1","message":"open in a session another harness runs"}"#
      )
        == .error(req: "d1", session: "s1", message: "open in a session another harness runs"))
  }

  @Test func aFileSessionsSummaryCarriesItsAgent() {
    let asleep = HarnessSessionSummary(object: [
      "state": "ok", "path": "docs/notes.md", "microspace": "ms", "agent": "asleep",
    ])
    #expect(asleep.isAgentAsleep)
    #expect(!asleep.isAgentAwake)
    #expect(asleep.agentSummary == nil)
    #expect(asleep.conversation == nil, "no conversation until the first line makes one")
    let awake = HarnessSessionSummary(object: [
      "state": "ok", "path": "docs/notes.md", "agent": "awake",
      "conversation": "2026-11-13-231500+1100",
      "agent_summary": ["state": "working", "gate": "prompt", "title": "MICA"],
    ])
    #expect(awake.isAgentAwake)
    #expect(awake.conversation == "2026-11-13-231500+1100")
    #expect(awake.agentSummary?.state == "working")
    #expect(awake.agentSummary?.gate == "prompt")
    let older = HarnessSessionSummary(object: ["state": "ok", "path": "a.md"])
    #expect(older.agent == nil, "an older harness: no file sessions")
  }

  // fx-macroharness 1.92.0, "Folder sessions: shells": fx-microprotocol's fixture summary.
  @Test func aFolderSessionsSummaryListsItsShells() throws {
    let line =
      #"{"shells":[{"name":"1","sandboxed":true,"busy":true},{"name":"2","sandboxed":true,"busy":false},{"name":"!","sandboxed":false,"busy":false}]}"#
    let summary = HarnessSessionSummary(object: try #require(try object(line) as? [String: Any]))
    #expect(
      summary.shells == [
        HarnessShell(name: "1", sandboxed: true, busy: true),
        HarnessShell(name: "2", sandboxed: true, busy: false),
        HarnessShell(name: "!", sandboxed: false, busy: false),
      ])
    #expect(HarnessSessionSummary(object: ["shells": []]).shells == [], "before shell 1 starts")
    #expect(HarnessSessionSummary(object: ["state": "idle"]).shells == nil, "no terminal")
    #expect(
      HarnessSessionSummary(object: ["shells": [["sandboxed": true]]]).shells == [],
      "a shell without a name is skipped")
  }

  // fx-macroharness 1.6.0, "Making a microspace": the docs' own lines.
  @Test func makeMicrospaceIsWrittenAndAnsweredAsTheDocsShowThem() throws {
    #expect(
      try object(HarnessRequest.makeMicrospace(location: "some/folder").wireLine(req: "r21"))
        == object(#"{"type":"make-microspace","req":"r21","location":"some/folder"}"#),
      "no address: the default")
    #expect(
      try object(
        HarnessRequest.makeMicrospace(location: "some/folder", address: "code").wireLine(req: "r"))
        == object(#"{"type":"make-microspace","req":"r","location":"some/folder","address":"code"}"#))
    #expect(HarnessRequest.makeMicrospace(location: "x").session == nil)
    let made = HarnessMessage(
      line: #"{"type":"microspace-made","req":"r21","location":"some/folder","address":"folder"}"#)
    #expect(made == .microspaceMade(req: "r21", location: "some/folder", address: "folder"))
    #expect(made?.req == "r21")
    #expect(made?.session == nil)
    #expect(
      HarnessMessage(line: #"{"type":"microspace-made","req":"r","location":"x"}"#)
        == .unknown(type: "microspace-made"), "no address: not decoded")
  }

  @Test func listFoldersIsWrittenAndAnsweredAsTheDocsShowThem() throws {
    #expect(
      try object(HarnessRequest.listFolders(location: "some").wireLine(req: "r22"))
        == object(#"{"type":"list-folders","req":"r22","location":"some"}"#))
    #expect(
      try object(HarnessRequest.listFolders().wireLine(req: "r"))
        == object(#"{"type":"list-folders","req":"r"}"#), "no location: the root")
    #expect(HarnessRequest.listFolders(location: "x").session == nil)
    let listed = HarnessMessage(
      line: #"{"type":"folders","req":"r22","location":"some","folders":[{"name":"folder","location":"some/folder","eligible":true},{"name":"ms","location":"some/ms","eligible":false,"reason":"some/ms is a microspace already"}]}"#
    )
    #expect(
      listed
        == .folders(
          req: "r22", location: "some",
          folders: [
            HarnessFolder(name: "folder", location: "some/folder", eligible: true),
            HarnessFolder(
              name: "ms", location: "some/ms", eligible: false,
              reason: "some/ms is a microspace already"),
          ]))
    #expect(listed?.req == "r22")
    #expect(listed?.session == nil)
  }

  @Test func aFoldersListSkipsItemsMissingTheirFields() {
    let listed = HarnessMessage(
      line: #"{"type":"folders","req":"r","location":".","folders":[{"name":"b","location":"a/b","eligible":false},{"name":"no location","eligible":true},{"location":"x","eligible":true},{"name":"c","location":"c","eligible":1,"reason":""},{"name":"d","location":"d","eligible":true,"reason":""}]}"#
    )
    #expect(
      listed
        == .folders(
          req: "r", location: ".",
          folders: [
            HarnessFolder(name: "b", location: "a/b", eligible: false),
            HarnessFolder(name: "d", location: "d", eligible: true),
          ]), "no name, no location, or not a boolean: skipped")
    #expect(
      HarnessMessage(line: #"{"type":"folders","req":"r","location":"."}"#)
        == .unknown(type: "folders"), "no list: not decoded")
    #expect(
      HarnessMessage(line: #"{"type":"folders","req":"r","folders":[]}"#)
        == .unknown(type: "folders"), "no location: not decoded")
  }

  @Test func theDefaultAddressIsTheHarnesss() {
    // fx-macroharness's own cases (`make/tests.rs`).
    #expect(HarnessMicrospace.defaultAddress(forFolderNamed: "Odd Name_2") == "oddname2")
    #expect(HarnessMicrospace.defaultAddress(forFolderNamed: "fx-Macroharness") == "fxmacroharness")
    #expect(HarnessMicrospace.defaultAddress(forFolderNamed: "Code Base") == "codebase")
    #expect(HarnessMicrospace.defaultAddress(forFolderNamed: "__") == "")
    #expect(HarnessMicrospace.defaultAddress(forFolderNamed: "café") == "caf", "ASCII only")
    #expect(HarnessMicrospace.isAddress("Code2"))
    for bad in ["fx-mica", "", "é", "a b"] { #expect(!HarnessMicrospace.isAddress(bad), "\(bad)") }
  }
}

/// A `hello`'s `host` and `anonymous`, beside the case.
@Suite struct HarnessHelloInfoTests {
  @Test func theHostAndAnonymousAreRead() {
    let info = HarnessHelloInfo(
      line: #"{"type":"hello","protocol":1,"version":"0.14.0","kinds":[],"root":"","client":2,"anonymous":true,"host":{"id":"0f0b","name":"example-mac"}}"#)
    #expect(info == HarnessHelloInfo(host: .init(id: "0f0b", name: "example-mac"), anonymous: true))
  }

  @Test func whatIsMissingIsNilOrFalse() {
    let line = #"{"type":"hello","protocol":1,"version":"0.6.0","kinds":[],"root":"/r","client":1}"#
    #expect(HarnessHelloInfo(line: line) == HarnessHelloInfo())
    let nameless = #"{"type":"hello","protocol":1,"version":"1","client":1,"host":{"id":"abc"}}"#
    #expect(HarnessHelloInfo(line: nameless)?.host == .init(id: "abc", name: "abc"))
    let empty = #"{"type":"hello","protocol":1,"version":"1","client":1,"host":{"id":"","name":"x"}}"#
    #expect(HarnessHelloInfo(line: empty)?.host == nil)
  }

  @Test func onlyAHelloHasOne() {
    #expect(HarnessHelloInfo(line: #"{"type":"pong","note":"hello"}"#) == nil)
    #expect(HarnessHelloInfo(line: "hello") == nil)
  }
}

/// Scratch microspaces (fx-macroharness 1.92.0; mitp `docs/scratch.md`), against mitp's
/// fixture `docs/fixtures/scratch.jsonl` (copied as `Fixtures/scratch.jsonl`, and kept equal to
/// it by `AuditFixtureDriftTests`).
@Suite struct ScratchWireTests {
  private func lines() throws -> [String] {
    let url = try #require(
      Bundle.module.url(forResource: "scratch", withExtension: "jsonl", subdirectory: "Fixtures"))
    return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
  }

  private func object(_ line: String) throws -> NSDictionary {
    try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? NSDictionary)
  }

  /// The fixture's line whose `req` is `req` and whose type is `type`.
  private func line(_ type: String, req: String) throws -> String {
    try #require(try lines().first { $0.contains(#""type":"\#(type)""#) && $0.contains(#""req":"\#(req)""#) })
  }

  @Test func theRequestsAreWrittenAsTheFixtureHasThem() throws {
    let requests: [(HarnessRequest, String, String)] = [
      (.scratchNew(), "scratch-new", "r1"),
      (.scratchNew(name: "Tax questions"), "scratch-new", "r2"),
    ]
    for (request, type, req) in requests {
      #expect(try object(request.wireLine(req: req)) == object(line(type, req: req)), "\(type) \(req)")
      #expect(request.session == nil)
    }
  }

  @Test func theAnswersDecode() throws {
    #expect(
      HarnessMessage(line: try line("scratch-made", req: "r2"))
        == .scratchMade(
          req: "r2", location: "/Users/me/.local/state/fx-agents/scratch/scratch",
          name: "scratch", session: "s8"))
    #expect(HarnessMessage(line: try line("scratch-made", req: "r1"))?.req == "r1")
    // The dropped answers (an older hub's) are unknown types now.
    #expect(
      HarnessMessage(line: #"{"type":"scratch-moved","req":"r6"}"#) == .unknown(type: "scratch-moved"))
    #expect(
      HarnessMessage(line: #"{"type":"scratch-trashed","req":"r8"}"#)
        == .unknown(type: "scratch-trashed"))
  }

  @Test func aScratchNoteRequestAndItsAnswer() throws {
    #expect(
      try object(HarnessRequest.scratchNoteNew.wireLine(req: "r1"))
        == object(#"{"type":"scratch-note-new","req":"r1"}"#))
    #expect(HarnessRequest.scratchNoteNew.session == nil)
    let made = HarnessMessage(
      line:
        #"{"type":"scratch-note-made","req":"r1","path":"/s/scratch/notes/a.md","location":"/s/scratch","id":"e7"}"#
    )
    #expect(
      made
        == .scratchNoteMade(
          req: "r1", path: "/s/scratch/notes/a.md", location: "/s/scratch", session: "e7"))
    #expect(made?.req == "r1")
    #expect(made?.session == "e7", "the editor session is the one to attach to")
    // a field missing, or of the wrong type, is no answer
    for text in [
      #"{"type":"scratch-note-made","path":"/a.md","location":"/s"}"#,
      #"{"type":"scratch-note-made","path":"/a.md","id":"e7"}"#,
      #"{"type":"scratch-note-made","location":"/s","id":"e7"}"#,
      #"{"type":"scratch-note-made","path":"/a.md","location":"/s","id":7}"#,
    ] {
      if case .scratchNoteMade? = HarnessMessage(line: text) { Issue.record("decoded: \(text)") }
    }
  }

  @Test func theRefusalsDecodeWithTheirReasons() throws {
    let expected: [String: ScratchRefusal] = [
      "r3": .exists, "r4": .badName
    ]
    for (req, reason) in expected {
      guard case .scratchRefused(let r, let got, let message)? = HarnessMessage(line: try line("scratch-refused", req: req))
      else {
        Issue.record("\(req) didn't decode as a refusal")
        continue
      }
      #expect(r == req)
      #expect(got == reason)
      #expect(!message.isEmpty)
    }
    #expect(ScratchRefusal(wire: "failed") == .failed)
    #expect(ScratchRefusal(wire: "full-moon") == .other("full-moon"), "a reason this build doesn't know")
  }

  @Test func theScratchRowsAreMarkedAndTitled() throws {
    let listing = try #require(try lines().first { $0.contains(#""type":"microspaces""#) })
    guard case .microspaces(_, let items)? = HarnessMessage(line: listing) else {
      Issue.record("no microspaces")
      return
    }
    #expect(items.map(\.scratch) == [false, true])
    #expect(items[0].title == nil)
    #expect(items[0].displayName == "fx-microprotocol")
    #expect(items[1].title == nil)
    #expect(items[1].displayName == "scratch")
    #expect(items[1].location.hasPrefix("/"), "a scratch row's location is absolute")
  }
}

/// Browsing (mitp `docs/browse.md`), against mitp's fixture `docs/fixtures/browse.jsonl`
/// (copied as `Fixtures/browse.jsonl`).
@Suite struct BrowseWireTests {
  private func lines() throws -> [String] {
    let url = try #require(
      Bundle.module.url(forResource: "browse", withExtension: "jsonl", subdirectory: "Fixtures"))
    return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
  }

  private func object(_ line: String) throws -> NSDictionary {
    try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? NSDictionary)
  }

  private func line(_ type: String, req: String) throws -> String {
    try #require(
      try lines().first {
        $0.contains(#""type":"\#(type)""#) && $0.contains(#""req":"\#(req)""#)
      })
  }

  @Test func theRequestsAreWrittenAsTheFixtureHasThem() throws {
    let requests: [(HarnessRequest, String, String)] = [
      (.listDir(microspace: "."), "list-dir", "r1"),
      (.listDir(microspace: "fx-microprotocol", path: "docs", dotFiles: true), "list-dir", "r2"),
      (.listDir(microspace: "fx-microprotocol", path: "../secrets"), "list-dir", "r3"),
      (
        .conversationHistory(conversation: "2026-11-14-060509+1100", limit: 2),
        "conversation-history", "r7"
      ),
      (
        .conversationHistory(
          conversation: "2026-11-14-060509+1100", microspace: "fx-microprotocol", before: "c3",
          limit: 2), "conversation-history", "r8"
      ),
      (
        .conversationHistory(conversation: "2026-11-14-060509+1100", before: "nonsense"),
        "conversation-history", "r9"
      ),
    ]
    for (request, type, req) in requests {
      #expect(try object(request.wireLine(req: req)) == object(line(type, req: req)), "\(req)")
      #expect(request.session == nil)
    }
  }

  @Test func theListingsDecode() throws {
    guard
      case .dirListing(let req, let microspace, let path, let entries)? = HarnessMessage(
        line: try line("dir-listing", req: "r2"))
    else { Issue.record("r2 didn't decode"); return }
    #expect(req == "r2")
    #expect(microspace == "fx-microprotocol")
    #expect(path == "docs")
    #expect(
      entries.first
        == HarnessDirEntry(
          name: "fixtures", kind: .folder, size: 0, modified: "2026-11-14T21:20:05+11:00"))
    #expect(entries.contains { $0.name == ".DS_Store" && $0.kind == .file && $0.size == 6148 })
    guard
      case .dirListing(_, _, _, let root)? = HarnessMessage(
        line: try line("dir-listing", req: "r1"))
    else { Issue.record("r1 didn't decode"); return }
    #expect(root.contains { $0.kind == .microspace && $0.kind.isFolder })
  }

  @Test func theRefusalsDecodeWithTheirReasons() throws {
    let expected: [String: BrowseRefusal] = [
      "r3": .badPath, "r4": .outside, "r5": .notAFolder, "r6": .notFound, "r9": .badCursor,
      "r10": .notFound,
    ]
    for (req, reason) in expected {
      guard
        case .browseRefused(let r, let got, let message)? = HarnessMessage(
          line: try line("browse-refused", req: req))
      else { Issue.record("\(req) didn't decode as a refusal"); continue }
      #expect(r == req)
      #expect(got == reason)
      #expect(!message.isEmpty)
    }
    #expect(BrowseRefusal(wire: "weird") == .other("weird"))
    #expect(HarnessDirKind(wire: "pipe") == .other("pipe"))
  }

  @Test func theHistoryPagesDecode() throws {
    guard
      case .historyPage(let req, let conversation, let entries, let before, let more)? =
        HarnessMessage(line: try line("history-page", req: "r7"))
    else { Issue.record("r7 didn't decode"); return }
    #expect(req == "r7")
    #expect(conversation == "2026-11-14-060509+1100")
    #expect(!entries.isEmpty)
    #expect(before == "c3")
    #expect(more)
    for entry in entries { _ = try object(entry) }
    guard
      case .historyPage(_, _, _, let last, let lastMore)? = HarnessMessage(
        line: try line("history-page", req: "r8"))
    else { Issue.record("r8 didn't decode"); return }
    #expect(last == nil)
    #expect(!lastMore)
  }
}
