#if os(macOS) || os(Linux)
  import Foundation
  @testable import MacroHarness
  import Testing

  /// `HarnessProcess` against a fake harness (`Fixtures/fake-harness.zsh`, run by zsh,
  /// which pipes rather than staging temp files, so it runs in the sandbox too): the
  /// lifecycle link, replies over a real pipe, a refusal, and an exit.
  struct ProcessTests {
    /// Events as they arrive, and a way to wait for one.
    final class Events: @unchecked Sendable {
      private let lock = NSLock()
      private var _all: [HarnessProcess.Event] = []
      var all: [HarnessProcess.Event] { lock.withLock { _all } }
      func add(_ event: HarnessProcess.Event) { lock.withLock { _all.append(event) } }

      var messages: [HarnessMessage] {
        all.compactMap { if case .message(let m) = $0 { m } else { nil } }
      }

      /// Waits (up to five seconds) until `ready` holds.
      func wait(_ ready: @escaping ([HarnessProcess.Event]) -> Bool) async throws {
        let deadline = Date.now.addingTimeInterval(5)
        while !ready(all) {
          guard Date.now < deadline else { throw TimedOut(events: all) }
          try await Task.sleep(for: .milliseconds(10))
        }
      }

      func waitForExit() async throws -> Int32? {
        try await wait { $0.contains { if case .exited = $0 { true } else { false } } }
        for case .exited(let code) in all { return code }
        return nil
      }
    }

    struct TimedOut: Error, CustomStringConvertible {
      let events: [HarnessProcess.Event]
      var description: String { "timed out; events so far: \(events)" }
    }

    private static func script() throws -> URL {
      try #require(Bundle.module.url(forResource: "fake-harness", withExtension: "zsh", subdirectory: "Fixtures"))
    }

    private func harness(
      environment: [String: String] = [:]
    ) throws -> (HarnessProcess, Events) {
      let events = Events()
      var env = ProcessInfo.processInfo.environment
      env.merge(environment) { $1 }
      let process = HarnessProcess(
        executable: URL(fileURLWithPath: "/bin/zsh"), arguments: ["-f", try Self.script().path],
        environment: env, deliver: events.add)
      try process.start()
      return (process, events)
    }

    @Test func helloThenRepliesThenAStopOnClose() async throws {
      let (process, events) = try harness()
      try await events.wait { _ in events.messages.contains { if case .hello = $0 { true } else { false } } }
      #expect(process.client.root == "/tmp/macrospace")
      #expect(process.client.hello.map(HarnessClient.speaks) == true)
      #expect(process.client.clientID == 1)

      #expect(await process.client.request(.ping).req != nil)
      let started = await process.client.request(.start(kind: "agent", location: "ms"))
      guard case .started(_, "s1", "agent", "ms", 4242) = started else {
        Issue.record("not started: \(started)")
        return
      }
      try await events.wait { _ in events.messages.count >= 4 }
      #expect(
        events.messages[1]
          == .sessionStarted(
            session: "s1", kind: "agent", location: "ms",
            summary: HarnessSessionSummary(state: "running")))
      guard case .event("s1", let hello) = events.messages[2] else {
        Issue.record("no event: \(events.messages)")
        return
      }
      #expect(hello.contains(#""live-entries""#))

      let refusal = Box<String?>(nil)
      process.client.sendInput(session: "s1", payload: #"{"type":"line","text":"refuse-me"}"#) {
        refusal.value = $0
      }
      process.client.sendInput(session: "s1", payload: #"{"type":"line","text":"hello"}"#) { _ in
        Issue.record("an accepted input is never refused")
      }
      try await events.wait { _ in
        events.messages.contains { if case .gateResolved = $0 { true } else { false } }
      }
      #expect(refusal.value == "the `prompt` gate was already answered")

      process.close()
      #expect(try await events.waitForExit() == 0)
      #expect(
        Array(events.messages.suffix(2)) == [
          .sessionEnding(session: "s1", reason: .shutdown),
          .sessionEnded(session: "s1", reason: .shutdown, code: nil),
        ])
      #expect(!process.isRunning)
    }

    @Test func anExitFailsWaitingRequestsAndSaysWhy() async throws {
      let (process, events) = try harness()
      _ = await process.client.request(.ping)
      process.client.sendInput(session: "s1", payload: #"{"type":"line","text":"exit-now"}"#)
      let afterwards = Box<HarnessMessage?>(nil)
      process.client.send(.list) { afterwards.value = $0 }
      #expect(try await events.waitForExit() == 3)
      #expect(events.all.contains(.stderr("fake-harness: exiting as asked")))
      if case .error(_, _, HarnessClient.goneMessage, _)? = afterwards.value {
      } else {
        Issue.record("the waiting list got \(String(describing: afterwards.value))")
      }
      guard case .exited = events.all.last else {
        Issue.record("exited isn't last: \(events.all)")
        return
      }
    }

    @Test func aTerminalSessionsBytesGoBothWays() async throws {
      let (process, events) = try harness()
      let started = await process.client.request(
        .start(
          kind: HarnessKind.terminal, location: "ms",
          payload: harnessTerminalStartPayload(rows: 24, cols: 80)))
      guard case .started(_, "t1", "terminal", "ms", 4343) = started else {
        Issue.record("not started: \(started)")
        return
      }
      func terminal() -> [HarnessTerminalEvent] {
        events.messages.compactMap {
          if case .event("t1", let payload) = $0 { HarnessTerminalEvent(payload: payload) } else { nil }
        }
      }
      try await events.wait { _ in terminal().count >= 2 }
      #expect(terminal() == [.size(rows: 24, cols: 80, control: true), .output(Data("$ ".utf8))])

      process.client.sendInput(session: "t1", payload: HarnessTerminalInput.input(Data("ls\r".utf8)).payload)
      process.client.sendInput(session: "t1", payload: HarnessTerminalInput.resize(rows: 50, cols: 132).payload)
      try await events.wait { _ in terminal().count >= 4 }
      #expect(Array(terminal().suffix(2)) == [.output(Data("ls\r".utf8)), .size(rows: 50, cols: 132, control: true)])

      #expect(await process.client.request(.attach(session: "t1")).session == "t1")
      try await events.wait { _ in terminal().count >= 6 }
      #expect(
        Array(terminal().suffix(2)) == [
          .size(rows: 40, cols: 120, control: false), .output(Data("\u{1B}c$ ".utf8)),
        ], "a late watcher: its size first, then the redraw")
      process.close()
      _ = try await events.waitForExit()
    }

    @Test func summariesAndMicrospaces() async throws {
      let (process, events) = try harness()
      guard case .microspaces(_, let items) = await process.client.request(.microspaces) else {
        Issue.record("no microspaces")
        return
      }
      #expect(
        items == [
          HarnessMicrospace(location: ".", name: "macrospace"),
          HarnessMicrospace(location: "ms", name: "ms"),
        ])
      _ = await process.client.request(.start(kind: "agent", location: "ms"))
      let idle = HarnessSessionSummary(state: "idle", activity: "idle", title: "tabs")
      try await events.wait { _ in
        events.messages.contains(.sessionUpdated(session: "s1", summary: idle))
      }
      guard case .sessions(_, let list) = await process.client.request(.list) else {
        Issue.record("no sessions")
        return
      }
      var listed = idle
      listed.mail = 1
      listed.queued = [HarnessQueuedLine(id: "q1", source: "mail", text: "check your macromail")]
      #expect(list.map(\.summary) == [listed])
    }

    @Test func aLineQueuedAndTakenBack() async throws {
      let (process, events) = try harness()
      _ = await process.client.request(.start(kind: "agent", location: "ms"))
      #expect(process.client.clientID == 1, "the entry's client is this one")
      let queued = await process.client.request(.queue(session: "s1", text: "and tabs"))
      #expect(queued.session == "s1")
      guard case .queued(_, "s1", "q2") = queued else {
        Issue.record("not queued: \(queued)")
        return
      }
      let entry = HarnessQueuedLine(id: "q2", source: "watcher", client: 1, text: "and tabs")
      try await events.wait { _ in
        events.messages.contains {
          if case .sessionUpdated("s1", let summary) = $0 { summary.queued == [entry] } else { false }
        }
      }
      guard case .unqueued(_, "s1", "q2") = await process.client.request(.unqueue(session: "s1", id: "q2"))
      else {
        Issue.record("not unqueued")
        return
      }
      guard case .error = await process.client.request(.unqueue(session: "s1", id: "q1")) else {
        Issue.record("mail's entry taken back")
        return
      }
    }

    @Test func sharingTurnsTheListenerOnAndOff() async throws {
      let (process, events) = try harness()
      #expect(await process.client.request(.share(port: 8123, token: "tok")).isShared(port: 8123))
      #expect(await process.client.request(.share(port: nil, token: "tok")).isShared(port: 50123))
      let refused = await process.client.request(.share(port: 1, token: "tok"))
      guard case .error(_, _, "port 1 is in use", _) = refused else {
        Issue.record("not refused: \(refused)")
        return
      }
      guard case .unshared = await process.client.request(.unshare) else {
        Issue.record("not unshared")
        return
      }
      process.close()
      _ = try await events.waitForExit()
    }

    @Test func aHelloOfAnotherProtocolIsVisible() async throws {
      let (process, events) = try harness(environment: ["FAKE_PROTOCOL": "2"])
      try await events.wait { _ in !events.messages.isEmpty }
      #expect(process.client.hello.map(HarnessClient.speaks) == false)
      process.close()
      _ = try await events.waitForExit()
    }

    @Test func aMissingExecutableThrows() {
      let process = HarnessProcess(
        executable: URL(fileURLWithPath: "/nonexistent/fx-macroharness"), arguments: [],
        deliver: { _ in })
      #expect(throws: (any Error).self) { try process.start() }
    }

    final class Box<T>: @unchecked Sendable {
      private let lock = NSLock()
      private var _value: T
      init(_ value: T) { _value = value }
      var value: T {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
      }
    }
  }
  extension HarnessMessage {
    fileprivate func isShared(port: Int) -> Bool {
      if case .shared(_, port) = self { true } else { false }
    }
  }
#endif
