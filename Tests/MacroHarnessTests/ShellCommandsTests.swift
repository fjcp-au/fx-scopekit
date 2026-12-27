import Foundation
import Testing

@testable import MacroHarness

/// A shell's command, its queue and its uncollected ones, on a session summary
/// (fx-microprotocol 6.1.0, `docs/shells.md`, "The summary's `command`"), against mitp's
/// fixture `docs/fixtures/shell.jsonl` (copied as `Fixtures/shell.jsonl`, kept equal to it by
/// `AuditFixtureDriftTests`).
@Suite struct ShellCommandsTests {
  /// The shells of each `summary` line of the fixture, in order.
  private func summaries() throws -> [[HarnessShell]] {
    let url = try #require(
      Bundle.module.url(forResource: "shell", withExtension: "jsonl", subdirectory: "Fixtures"))
    let text = try String(contentsOf: url, encoding: .utf8)
    return try text.split(separator: "\n").compactMap { line in
      let object = try #require(
        try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
      guard object["link"] as? String == "summary",
        let wire = object["wire"] as? [String: Any], let shells = wire["shells"] as? [[String: Any]]
      else { return nil }
      return shells.compactMap(HarnessShell.init(object:))
    }
  }

  /// The summaries that carry a command: the fixture's first is a harness's plain one, as an
  /// older harness sends it.
  private func withCommands() throws -> [[HarnessShell]] { Array(try summaries().dropFirst()) }

  private func date(_ text: String) -> Date? { HarnessDateTime.date(from: text) }

  @Test func theFixtureSummariesDecodeEveryShell() throws {
    let all = try summaries()
    #expect(all.map(\.count) == [3, 3, 3, 3, 3, 3])
    #expect(all.flatMap { $0 }.allSatisfy { !$0.name.isEmpty })
    #expect(all[0].allSatisfy { $0.command == nil && $0.queued == 0 && $0.uncollected == 0 })
    #expect(all[0].map(\.backgroundCount) == [0, 0, 0])
  }

  @Test func aBackgroundCommandAndOneQueuedBehindARunningOne() throws {
    let shells = try #require(try withCommands().first)
    let first = shells[0]
    #expect(first.busy)
    #expect(
      first.command
        == HarnessShellCommand(
          id: "h4", text: "npm run dev", origin: "agent", state: .background,
          started: date("2026-11-24T06:10:02+08:00")))
    #expect(first.uncollected == 1)
    #expect(first.queued == 0)
    let second = shells[1]
    #expect(second.command?.state == .running)
    #expect(second.command?.text == "cargo build")
    #expect(second.queued == 2)
    #expect(second.uncollected == 0)
    #expect(shells[2].command == nil, "an idle shell has no command")
  }

  @Test func endedCommandsCarryTheirEndAndStatus() throws {
    let shells = try withCommands()[1]
    let finished = try #require(shells[0].command)
    #expect(finished.state == .finished)
    #expect(finished.ended == date("2026-11-24T06:03:55+08:00"))
    #expect(finished.status == 0)
    let stopped = try #require(shells[1].command)
    #expect(stopped.state == .stopped)
    #expect(stopped.status == 130)
    #expect(shells[1].uncollected == 1)
    let failed = try #require(shells[2].command)
    #expect(failed.state == .failed)
    #expect(failed.status == 101)
    #expect(!shells[0].busy, "an ended command leaves the shell idle")
  }

  @Test func aHumansCommandIsMarkedAndQueuedOnesCounted() throws {
    let shells = try withCommands()[2]
    let command = try #require(shells[1].command)
    #expect(command.isHuman)
    #expect(command.origin == "human")
    #expect(shells[1].queued == 1)
    #expect(!HarnessShellCommand(id: "x", origin: "agent").isHuman)
    #expect(HarnessShellCommand(id: "x", origin: "human-shared").isHuman)
  }

  @Test func theBadgeCountsBackgroundAndUncollectedCommands() throws {
    let all = try withCommands()
    #expect(all[0].map(\.backgroundCount) == [2, 0, 0], "background, plus the uncollected one")
    #expect(all[1].map(\.backgroundCount) == [1, 2, 1], "ended and not collected, plus uncollected")
    #expect(all[2].map(\.backgroundCount) == [0, 0, 0], "a running or an idle shell has none")
  }

  @Test func theBadgeIsTheSessionsShellsTogether() throws {
    let all = try withCommands()
    func summary(_ shells: [HarnessShell]?) -> HarnessSessionSummary {
      HarnessSessionSummary(shells: shells)
    }
    #expect(summary(all[0]).backgroundCommandCount == 2)
    #expect(summary(all[1]).backgroundCommandCount == 4)
    #expect(summary(all[2]).backgroundCommandCount == 0)
    #expect(summary(nil).backgroundCommandCount == 0, "no shells, no badge")
    #expect(summary([]).backgroundCommandCount == 0)
  }

  @Test func aFileSessionsAgentCarriesTheSameFields() {
    let summary = HarnessSessionSummary(object: [
      "path": "notes.md", "agent": "awake",
      "agent_summary": [
        "state": "working",
        "shells": [
          [
            "name": "1", "sandboxed": true, "busy": true,
            "command": ["id": "h4", "text": "npm run dev", "state": "background"],
            "uncollected": 2,
          ]
        ],
      ],
    ])
    #expect(summary.agentSummary?.shells?.first?.command?.state == .background)
    #expect(summary.agentSummary?.backgroundCommandCount == 3)
  }

  @Test func aStateWeDontKnowReadsAsRunning() {
    let shell = HarnessShell(object: [
      "name": "1", "sandboxed": true, "busy": true,
      "command": ["id": "h1", "text": "x", "origin": "agent", "state": "paused-by-aliens"],
    ])
    #expect(shell?.command?.state == .running)
    #expect(HarnessShellCommandState(wire: nil) == .running)
    #expect(HarnessShellCommandState(wire: "background") == .background)
    #expect(HarnessShellCommandState.allCases.map(\.wire).sorted()
      == ["background", "failed", "finished", "queued", "running", "stopped"])
  }

  @Test func aLabelNamesTheShellAndTheNumberIsTheFallback() throws {
    // fx-microprotocol 6.4.0: the fixture's fifth summary names shells 1 and 2, not `!`.
    let named = try summaries()[4]
    #expect(named.map(\.label) == ["dev-server", "cargo-build", nil])
    #expect(named.map(\.displayName) == ["dev-server", "cargo-build", "!"])
    #expect(named.map(\.name) == ["1", "2", "!"], "the id stays the number")
    #expect(named[0].command?.state == .background, "a label doesn't disturb the rest")
    #expect(try summaries().prefix(4).flatMap { $0 }.allSatisfy { $0.label == nil })
  }

  @Test func aLabelThatIsEmptyOrNotAStringIsNone() {
    func shell(_ label: Any) -> HarnessShell? {
      HarnessShell(object: ["name": "1", "sandboxed": true, "busy": false, "label": label])
    }
    #expect(shell("")?.label == nil)
    #expect(shell(7)?.label == nil)
    #expect(shell("build")?.displayName == "build")
    #expect(HarnessShell(name: "3").displayName == "3")
  }

  @Test func aHarnessWithoutTheFieldsHasNoneOfThem() {
    let shell = HarnessShell(object: ["name": "1", "sandboxed": true, "busy": true])
    #expect(shell == HarnessShell(name: "1", sandboxed: true, busy: true))
    #expect(shell?.command == nil)
    #expect(shell?.queued == 0)
    #expect(shell?.uncollected == 0)
    #expect(shell?.canStop == false, "an older harness refuses shell-stop: never offered")
  }

  @Test func aBadFieldCostsOnlyItself() {
    let bad = HarnessShell(object: [
      "name": "1", "sandboxed": true, "busy": true, "command": "npm run dev",
      "queued": "many", "uncollected": -3,
    ])
    #expect(bad?.name == "1")
    #expect(bad?.command == nil, "a command that isn't an object reads as none")
    #expect(bad?.queued == 0)
    #expect(bad?.uncollected == 0, "never negative")
    let noID = HarnessShell(object: [
      "name": "1", "sandboxed": true, "busy": true, "command": ["text": "x", "state": "running"],
    ])
    #expect(noID?.command == nil, "a command without an id can't be stopped, so isn't one")
  }

  @Test func stopIsOfferedOnlyWhereThereIsARunningCommandToStop() throws {
    let all = try summaries().flatMap { $0 }
    func shell(_ state: HarnessShellCommandState?) -> HarnessShell {
      HarnessShell(
        name: "1", busy: state != nil,
        command: state.map { HarnessShellCommand(id: "h1", state: $0) })
    }
    #expect(shell(.running).canStop)
    #expect(shell(.background).canStop)
    #expect(!shell(.queued).canStop, "a queued command isn't touched by Stop")
    #expect(!shell(.finished).canStop)
    #expect(!shell(.failed).canStop)
    #expect(!shell(.stopped).canStop)
    #expect(!shell(nil).canStop)
    #expect(all.filter(\.canStop).map(\.name) == ["1", "2", "2", "1", "1"], "the labelled summary's shell 1 is a background command, and the sleeping one runs")
  }

  @Test func aSleepingShellCarriesItsStatusAndWhenItWakes() throws {
    let sleeper = try #require(try summaries().last?.first)
    #expect(sleeper.status == .sleeping)
    #expect(sleeper.workerStatus == .sleeping)
    #expect(sleeper.busy, "a sleeping shell stays busy")
    #expect(sleeper.command?.state == .running)
    #expect(sleeper.command?.wakes == date("2026-12-05T09:05:00+08:00"))
    #expect(try summaries().dropLast().flatMap { $0 }.allSatisfy { $0.command?.wakes == nil })
  }

  @Test func elapsedIsTheRunsLengthAndNeverNegative() {
    let start = Date(timeIntervalSince1970: 1_000)
    let running = HarnessShellCommand(id: "h1", state: .running, started: start)
    #expect(running.elapsed(now: start.addingTimeInterval(90)) == 90)
    #expect(running.elapsed(now: start.addingTimeInterval(-5)) == 0, "a clock behind the Mac's")
    let ended = HarnessShellCommand(
      id: "h1", state: .finished, started: start, ended: start.addingTimeInterval(30), status: 0)
    #expect(ended.elapsed(now: start.addingTimeInterval(9_000)) == 30, "once ended, its run")
    let queued = HarnessShellCommand(id: "h1", state: .queued, started: start)
    #expect(queued.elapsed(now: start.addingTimeInterval(60)) == nil, "its start is when it was queued")
    #expect(HarnessShellCommand(id: "h1").elapsed() == nil, "no start, no age")
  }
}
