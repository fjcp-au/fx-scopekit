#if os(macOS) || os(Linux)
  import Foundation
  import MicroProtocol
  import Testing

  /// A real process speaking the protocol: the stand-in MICA script in Fixtures, run by
  /// python3, through MicaSession's pipes.
  @Suite(.serialized)
  struct SessionTests {
    /// Everything a session delivered, safe to read from the test while it arrives.
    final class Received: @unchecked Sendable {
      private let lock = NSLock()
      private var outputs: [MicaOutput] = []

      func add(_ output: MicaOutput) { lock.withLock { outputs.append(output) } }
      var all: [MicaOutput] { lock.withLock { outputs } }

      /// Waits until `condition` holds for what has arrived (or fails after `timeout`).
      func wait(
        timeout: Duration = .seconds(10), _ what: String,
        until condition: ([MicaOutput]) -> Bool
      ) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition(all) {
          guard ContinuousClock.now < deadline else {
            Issue.record("timed out waiting for \(what); got \(all)")
            throw CancellationError()
          }
          try await Task.sleep(for: .milliseconds(20))
        }
      }

      func prompts() -> Int {
        all.count {
          if case .message(.prompt) = $0 { true } else { false }
        }
      }

      var exited: Bool {
        all.contains { if case .exited = $0 { true } else { false } }
      }
    }

    private func session(log: URL? = nil) throws -> (MicaSession, Received) {
      let script = try WireTests.fixture("stand-in-mica.py")
      let received = Received()
      var environment = ProcessInfo.processInfo.environment
      if let log { environment["MICA_STANDIN_LOG"] = log.path }
      let session = MicaSession(
        executable: URL(fileURLWithPath: "/usr/bin/env"), arguments: ["python3", script.path],
        environment: environment, currentDirectory: FileManager.default.temporaryDirectory,
        deliver: { received.add($0) })
      try session.start()
      return (session, received)
    }

    @Test func startupDeliversHelloFirstAndStderrAsDiagnostics() async throws {
      let (session, received) = try session()
      try await received.wait("the first prompt") { _ in received.prompts() == 1 }
      let all = received.all
      let protocolLines = all.filter { if case .message = $0 { true } else { false } }
      #expect(
        protocolLines.first
          == .message(.hello(protocolVersion: 2, version: "0.0.0-stand-in", features: [])))
      #expect(all.contains(.diagnostic("a diagnostic")))
      #expect(all.contains(.message(.conversationChanged(id: "c-1"))))
      session.send(.quit)
      try await received.wait("the exit") { _ in received.exited }
      #expect(received.all.last == .exited(0), "exit comes last")
    }

    @Test func aTurnAndEachGateRoundTrip() async throws {
      let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(
        "mica-session-\(UUID().uuidString).log")
      defer { try? FileManager.default.removeItem(at: scratch) }
      let (session, received) = try session(log: scratch)
      try await received.wait("a prompt") { _ in received.prompts() == 1 }

      session.send(.line("hello"))
      try await received.wait("the echo") {
        $0.contains(.message(.answer(text: "you said: hello")))
      }

      session.send(.line("approve me"))
      try await received.wait("the approval") {
        $0.contains(.message(.approve(command: "git push", detail: "all of it")))
      }
      session.send(.decision("y: fine"))
      try await received.wait("the decision") {
        $0.contains(.message(.answer(text: "decision: y: fine")))
      }

      session.send(.line("ask me"))
      try await received.wait("the question") {
        $0.contains(.message(.reply(request: "Which branch?")))
      }
      session.send(.answer("main"))
      try await received.wait("the answer") { $0.contains(.message(.answer(text: "got: main"))) }

      session.send(.line("$ls"))
      try await received.wait("the gate") {
        $0.contains(.message(.shell(command: "ls", shared: false, cwd: ".")))
      }
      // The client ran it (MACS does, since 4 Nov) and says how it went.
      session.send(.shell(command: "ls", output: "a\n", code: 2))
      try await received.wait("the acknowledgement") {
        $0.contains(
          .message(
            .notice(
              text: "[client ran: ls, code 2, output 'a\\n']", voice: .plain, blankAfter: true,
              separate: false)))
      }
      #expect(
        try String(contentsOf: scratch, encoding: .utf8).contains(
          #"{"code":2,"command":"ls","output":"a\n","type":"shell"}"#),
        "the gate's reply was the run")
      #expect(
        !received.all.contains { if case .message(.shellStarted) = $0 { true } else { false } },
        "nothing ran core-side")

      session.send(.quit)
      try await received.wait("the exit") { _ in received.exited }
      let sent = try String(contentsOf: scratch, encoding: .utf8).split(separator: "\n")
      #expect(sent.first == #"{"text":"hello","type":"line"}"#)
      #expect(sent.last == #"{"type":"quit"}"#)
    }

    /// The whole exchange as MACS runs it: a `$$` line gets a `shell` gate, a real
    /// `ShellEscape` runs the command, and the transcript's answer carries its output and
    /// code back to MICA, which files it. The transcript is main-actor state, so the test
    /// hops for each touch of it.
    @Test func aShellGateIsAnsweredWithTheRunTheClientMade() async throws {
      let transcript = await MicaTranscript()
      await transcript.started()
      let (session, received) = try session()
      try await received.wait("a prompt") { _ in received.prompts() == 1 }

      session.send(.line("$$echo made; exit 3"))
      try await received.wait("the gate") {
        $0.contains(.message(.shell(command: "echo made; exit 3", shared: true, cwd: ".")))
      }
      await transcript.apply(.message(.shell(command: "echo made; exit 3", shared: true, cwd: ".")))
      let events = ShellEscapeTests.Events()
      let escape = ShellEscape(
        executable: "/bin/sh", arguments: ["-c", "echo made; exit 3"], environment: [:],
        currentDirectory: nil, deliver: events.add)
      try escape.start()
      let (output, code) = try await events.finished()
      let reply = await transcript.answerShell(output: output, code: code)
      #expect(reply == .shell(command: "echo made; exit 3", output: "made\n", code: 3))
      session.send(try #require(reply))
      try await received.wait("MICA filing it") {
        $0.contains(.message(.notice(text: "[added to the conversation]", voice: .harness, blankAfter: false, separate: true)))
      }
      #expect(
        received.all.contains(
          .message(
            .notice(
              text: "[client ran: echo made; exit 3, code 3, output 'made\\n']", voice: .plain,
              blankAfter: true, separate: false))))
      let gate = await transcript.gate
      #expect(gate == nil, "the answer closed the gate")

      session.send(.quit)
      try await received.wait("the exit") { _ in received.exited }
    }

    @Test func anExitCodeComesThrough() async throws {
      let (session, received) = try session()
      try await received.wait("a prompt") { _ in received.prompts() == 1 }
      session.send(.line("exit 3"))
      try await received.wait("the exit") { _ in received.exited }
      #expect(received.all.last == .exited(3))
    }

    @Test func closingInputAtThePromptQuits() async throws {
      let (session, received) = try session()
      try await received.wait("a prompt") { _ in received.prompts() == 1 }
      session.closeInput()
      session.send(.line("ignored: input is closed"))
      try await received.wait("the exit") { _ in received.exited }
      #expect(received.all.last == .exited(0))
    }

    @Test func anInterruptCutsATurnShort() async throws {
      let (session, received) = try session()
      try await received.wait("a prompt") { _ in received.prompts() == 1 }
      session.send(.line("wait"))
      try await Task.sleep(for: .milliseconds(200))
      session.send(.interrupt)
      try await received.wait("the next prompt") { _ in received.prompts() == 2 }
      #expect(
        received.all.contains(
          .message(.notice(text: "[interrupted]", voice: .plain, blankAfter: true, separate: false))
        ))
      session.send(.quit)
      try await received.wait("the exit") { _ in received.exited }
    }

    @Test func endMidTurnQuitsPromptly() async throws {
      let (session, received) = try session()
      try await received.wait("a prompt") { _ in received.prompts() == 1 }
      session.send(.line("wait"))
      try await Task.sleep(for: .milliseconds(200))
      session.end(grace: .seconds(30))
      try await received.wait(timeout: .seconds(5), "the exit") { _ in received.exited }
      #expect(received.all.last == .exited(0), "closing stdin is enough, well inside the grace")
    }

    @Test func endEscalatesWhenMICADoesntListen() async throws {
      let (session, received) = try session()
      try await received.wait("a prompt") { _ in received.prompts() == 1 }
      session.send(.line("deaf"))
      try await Task.sleep(for: .milliseconds(200))
      session.end(grace: .milliseconds(300))
      try await received.wait("the exit") { _ in received.exited }
      #expect(received.all.last == .exited(nil), "SIGTERM after the grace")
    }

    @Test func aMissingExecutableThrows() {
      let session = MicaSession(
        executable: URL(fileURLWithPath: "/nonexistent/fx-microharness"), arguments: [],
        environment: [:], currentDirectory: FileManager.default.temporaryDirectory,
        deliver: { _ in })
      #expect(throws: (any Error).self) { try session.start() }
      session.end()  // harmless before a start
    }
  }
#endif
