#if os(macOS) || os(Linux)
  import Foundation
  @testable import MicroProtocol
  import Testing

  /// The `$`/`$$` runner, with `/bin/sh` standing in for the human's zsh. Interrupting a
  /// run signals its process group, which the sandbox denies, so those tests live in
  /// the app's `ShellEscapeHostTests` (the `swift-test` safe script runs them).
  @Suite(.serialized)
  struct ShellEscapeTests {
    /// Everything a run delivered, safe to read from the test while it arrives.
    final class Events: @unchecked Sendable {
      private let lock = NSLock()
      private var events: [ShellEscape.Event] = []

      @Sendable func add(_ event: ShellEscape.Event) { lock.withLock { events.append(event) } }
      var all: [ShellEscape.Event] { lock.withLock { events } }

      var result: (output: String, code: Int)? {
        for case .finished(let output, let code, _) in all { return (output, code) }
        return nil
      }

      /// Waits for the run's end (or fails after `timeout`).
      func finished(timeout: Duration = .seconds(10)) async throws -> (output: String, code: Int) {
        let deadline = ContinuousClock.now + timeout
        while true {
          if let result { return result }
          guard ContinuousClock.now < deadline else {
            Issue.record("timed out waiting for the run's end; got \(all)")
            throw CancellationError()
          }
          try await Task.sleep(for: .milliseconds(10))
        }
      }
    }

    private func run(
      _ script: String, in directory: URL? = nil, input: ShellEscape.Input = .none,
      reportMarker: String? = nil
    ) throws -> (ShellEscape, Events) {
      let events = Events()
      let escape = ShellEscape(
        executable: "/bin/sh", arguments: ["-c", script], environment: ["PATH": "/usr/bin:/bin"],
        currentDirectory: directory, input: input, reportMarker: reportMarker, deliver: events.add)
      try escape.start()
      return (escape, events)
    }

    @Test func itsOutputAndExitCodeComeBackWithStderrInOrder() async throws {
      let (_, events) = try run("echo one; echo two >&2; echo three; exit 4")
      let (output, code) = try await events.finished()
      #expect(output == "one\ntwo\nthree\n")
      #expect(code == 4)
      let chunks = events.all.compactMap { if case .output(let text) = $0 { text } else { nil } }
      #expect(chunks.joined() == output, "the chunks add up to the whole")
      #expect(events.all.last == .finished(output: output, code: 4), "finished comes last")
    }

    @Test func stdinIsDevNullSoAnInteractiveProgramDoesNotHang() async throws {
      let (_, events) = try run("cat; echo done")
      let (output, code) = try await events.finished()
      #expect(output == "done\n")
      #expect(code == 0)
    }

    @Test func itRunsInTheDirectoryGiven() async throws {
      let directory = FileManager.default.temporaryDirectory
      let (_, events) = try run("pwd -P", in: directory)
      let (output, _) = try await events.finished()
      let real = try #require(realpath(directory.path, nil))
      defer { free(real) }
      #expect(output == String(cString: real) + "\n")
    }

    @Test func aSignalDeathReportsAsAShellWould() async throws {
      let (_, events) = try run("kill -TERM $$")
      #expect(try await events.finished().code == 128 + Int(SIGTERM))
    }

    /// The app ignores SIGPIPE; the run must not inherit that, or `yes` never stops.
    @Test func sigpipeIsBackToItsDefault() async throws {
      let (_, events) = try run("yes | head -1")
      let (output, code) = try await events.finished()
      #expect(output == "y\n")
      #expect(code == 0)
    }

    @Test func aRunThatCannotStartThrows() {
      let missing = ShellEscape(
        executable: "/no/such/zsh", arguments: [], environment: [:], currentDirectory: nil,
        deliver: { _ in })
      #expect(throws: (any Error).self) { try missing.start() }
      let nowhere = ShellEscape(
        executable: "/bin/sh", arguments: ["-c", "true"], environment: [:],
        currentDirectory: URL(fileURLWithPath: "/no/such/directory"), deliver: { _ in })
      #expect(throws: (any Error).self) { try nowhere.start() }
    }

    @Test func anInterruptAfterTheEndDoesNothing() async throws {
      let (escape, events) = try run("echo hi")
      #expect(try await events.finished().code == 0)
      escape.interrupt()
      try await Task.sleep(for: .milliseconds(100))
      #expect(events.all.count { if case .finished = $0 { true } else { false } } == 1)
    }

    @Test func aCharacterSplitAcrossReadsWaitsForItsTail() {
      let e = Array("aé".utf8)
      #expect(ShellEscape.wholeCharacters(Array("abc".utf8)) == 3)
      #expect(ShellEscape.wholeCharacters(e) == 3)
      #expect(ShellEscape.wholeCharacters(Array(e[..<2])) == 1, "the é's tail is still to come")
      let crab = Array("🦀".utf8)
      #expect(ShellEscape.wholeCharacters(Array(crab[..<3])) == 0)
      #expect(ShellEscape.wholeCharacters([0x61, 0xFF, 0xFE]) == 3, "not UTF-8: sent as it is")
      #expect(ShellEscape.wholeCharacters([]) == 0)
    }

    // MARK: The final-directory report

    @Test func aReportIsCutOutOfTheOutputAndComesBackWithTheEnd() async throws {
      let (_, events) = try run(
        "echo one; printf 'MKdirMK' >&2; echo two; exit 3", reportMarker: "MK")
      let (output, code) = try await events.finished()
      #expect(output == "one\ntwo\n")
      #expect(code == 3, "the exit code stands")
      #expect(events.all.last == .finished(output: "one\ntwo\n", code: 3, report: "dir"))
      let chunks = events.all.compactMap { if case .output(let text) = $0 { text } else { nil } }
      #expect(chunks.joined() == output, "no chunk carries the report")
    }

    @Test func withoutAReportTheEndSaysNone() async throws {
      let (_, events) = try run("echo MK alone", reportMarker: "MK")
      _ = try await events.finished()
      #expect(events.all.last == .finished(output: "MK alone\n", code: 0, report: nil))
    }

    @Test func theFilterHandlesMarkersSplitAcrossReads() {
      var filter = ReportFilter(marker: "__mk__")
      var shown = ""
      for chunk in ["out\n__", "m", "k__/a/b", "\0/a__m", "k__", "tail_", "_x"] {
        shown += filter.feed(chunk)
      }
      shown += filter.flush()
      #expect(shown == "out\ntail__x")
      #expect(filter.report == "/a/b\0/a")
    }

    @Test func theLastWholeReportWinsAndAnUnclosedOneIsOutput() {
      var filter = ReportFilter(marker: "MK")
      var shown = filter.feed("aMK1MKbMK2MKcMKopen")
      shown += filter.flush()
      #expect(filter.report == "2")
      #expect(shown == "abcMKopen")
    }
  }
#endif
