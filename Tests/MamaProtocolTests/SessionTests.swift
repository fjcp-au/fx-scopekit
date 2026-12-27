#if os(macOS) || os(Linux)
  import Foundation
  import MamaProtocol
  import Testing

  /// A real process speaking the protocol: the stand-in mover in Fixtures, run by python3,
  /// through MacromailSession's pipes.
  @Suite(.serialized)
  struct SessionTests {
    /// Everything a session delivered, safe to read from the test while it arrives.
    final class Received: @unchecked Sendable {
      private let lock = NSLock()
      private var outputs: [MacromailOutput] = []

      func add(_ output: MacromailOutput) { lock.withLock { outputs.append(output) } }
      var all: [MacromailOutput] { lock.withLock { outputs } }

      func wait(
        timeout: Duration = .seconds(10), _ what: String,
        until condition: ([MacromailOutput]) -> Bool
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

      func reports() -> [[Microbox]] {
        all.compactMap { if case .message(.microboxes(let boxes)) = $0 { boxes } else { nil } }
      }

      var exited: Bool {
        all.contains { if case .exited = $0 { true } else { false } }
      }
    }

    private func session(exitCode: Int? = nil) throws -> (MacromailSession, Received) {
      let script = try WireTests.fixture("stand-in-mover.py")
      let received = Received()
      var environment = ProcessInfo.processInfo.environment
      if let exitCode { environment["MOVER_STANDIN_EXIT"] = "\(exitCode)" }
      let session = MacromailSession(
        executable: URL(fileURLWithPath: "/usr/bin/env"), arguments: ["python3", script.path],
        environment: environment, currentDirectory: FileManager.default.temporaryDirectory,
        deliver: { received.add($0) })
      try session.start()
      return (session, received)
    }

    @Test func helloAReportThenRequestsRoundTripAndClosingStdinSaysBye() async throws {
      let (session, received) = try session()
      try await received.wait("the first report") { _ in received.reports().count == 1 }
      #expect(
        received.all.first { if case .message = $0 { true } else { false } }
          == .message(.hello(version: "0.0.0-stand-in", protocolVersion: 1, intervalSeconds: 1)))
      #expect(received.all.contains(.diagnostic("a diagnostic")))

      session.send(.restart)
      try await received.wait("the restart's report") { _ in received.reports().count == 2 }
      #expect(received.reports().last?.first?.waiting == 1)

      session.send(.collectDeliver)
      try await received.wait("the delivery") { all in
        all.contains { if case .message(.delivered) = $0 { true } else { false } }
      }

      session.end()
      try await received.wait("the exit") { _ in received.exited }
      let tail = Array(received.all.suffix(2))
      #expect(tail == [.message(.bye), .exited(0)], "bye, then the exit, last")
    }

    @Test func aMoverThatWontStartReportsStderrAndItsCode() async throws {
      let (_, received) = try session(exitCode: 1)
      try await received.wait("the exit") { _ in received.exited }
      #expect(received.all.contains(.diagnostic("settings missing: run fx-macromail init")))
      #expect(received.all.last == .exited(1))
    }

    @Test func aMissingExecutableThrowsAtStart() {
      let session = MacromailSession(
        executable: URL(fileURLWithPath: "/nonexistent/fx-macromail"), arguments: [],
        environment: [:], currentDirectory: nil, deliver: { _ in })
      #expect(throws: (any Error).self) { try session.start() }
      session.send(.restart)  // harmless after a failed start
      session.end()
    }
  }
#endif
