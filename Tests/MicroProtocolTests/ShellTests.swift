import Foundation
import Testing

@testable import MicroProtocol

/// A folder session's terminal, the watchers' frames (fx-microprotocol 1.95.0,
/// `docs/shells.md`), over the fixture `Fixtures/v2/shell.jsonl` copied from
/// fx-microprotocol's `docs/fixtures/`.
struct ShellTests {
  struct Line {
    var link: String
    var isDown: Bool
    var wire: [String: Any]
  }

  static func lines() throws -> [Line] {
    let text = try String(contentsOf: WireTests.fixture("v2/shell.jsonl"), encoding: .utf8)
    return try text.split(separator: "\n").map { line in
      let object = try #require(
        try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
      return Line(
        link: object["link"] as? String ?? "", isDown: object["dir"] as? String == "down",
        wire: try #require(object["wire"] as? [String: Any]))
    }
  }

  @Test func everyWatcherFrameDownDecodes() throws {
    let down = try Self.lines().filter { $0.link == "watcher" && $0.isDown }
    #expect(!down.isEmpty)
    let events = try down.map { try #require(ShellEvent(object: $0.wire), "\($0.wire)") }
    #expect(events.first == .size(shell: "1", rows: 24, cols: 80, control: true))
    #expect(events.contains(.output(shell: "1", data: Data("$ ".utf8))))
    #expect(
      events.contains(
        .command(shell: "1", id: "h2", command: "cargo build", origin: .agent, call: "toolu_01S")))
    #expect(
      events.contains(
        .command(shell: "1", id: "h1", command: "cd docs", origin: .humanShared, call: nil)))
    #expect(
      events.contains(.done(shell: "1", id: "h2", status: 130, durationMs: 41200, cwd: "docs")))
    #expect(
      events.contains(.done(shell: "!", id: "h1", status: 0, durationMs: 2, cwd: nil)),
      "outside the microspace: no cwd")
    #expect(events.allSatisfy { ShellEvent.isShellFrame(type: Self.type(of: $0)) })
  }

  private static func type(of event: ShellEvent) -> String {
    switch event {
    case .output: "shell-output"
    case .size: "shell-size"
    case .command: "shell-command"
    case .done: "shell-done"
    }
  }

  /// What the Mac sends up is the fixture's own frames.
  @Test func everyWatcherFrameUpIsOneTheMacWrites() throws {
    let up = try Self.lines().filter { $0.link == "watcher" && !$0.isDown }
    let ours: [ShellInput] = [
      .input(shell: "1", data: Data([3])), .resize(shell: "1", rows: 40, cols: 120),
      .takeControl(shell: "1"), .takeControl(shell: "2", rows: 30, cols: 100), .open(),
      .open(sandboxed: false), .close(shell: "2"), .stop(shell: "1", id: "h4"),
    ]
    #expect(up.count == ours.count)
    for (line, input) in zip(up, ours) {
      #expect(NSDictionary(dictionary: input.object).isEqual(to: line.wire), "\(input)")
      let written = try #require(
        try JSONSerialization.jsonObject(with: Data(input.wireLine.utf8)) as? [String: Any])
      #expect(NSDictionary(dictionary: written).isEqual(to: line.wire))
    }
  }

  @Test func whatIsntAShellFrameIsntOne() {
    #expect(ShellEvent(object: ["type": "prompt"]) == nil)
    #expect(ShellEvent(object: ["type": "shell-output", "data": "JCA="]) == nil, "no shell")
    #expect(ShellEvent(object: ["type": "shell-newer", "shell": "1"]) == nil)
    #expect(ShellEvent.isShellFrame(type: "shell-newer"), "a newer one is skipped, not MICA's")
    #expect(!ShellEvent.isShellFrame(type: "shell"), "MICA's `shell` gate isn't one")
    #expect(ShellOrigin(wire: "something-new") == .agent)
  }

  @Test func durations() {
    #expect(ShellRun.durationText(ms: 4) == "4 ms")
    #expect(ShellRun.durationText(ms: 2300) == "2.3 s")
    #expect(ShellRun.durationText(ms: 41200) == "41 s")
    #expect(ShellRun.durationText(ms: 185_000) == "3m 5s")
    #expect(ShellRun.durationText(ms: 3_725_000) == "1h 2m")
  }

  // The composer's lines

  @MainActor
  @Test func aDollarLineNamesItsShellAndNothingElseDoes() throws {
    let t = MicaTranscript()
    t.started()
    func line(_ text: String, _ shell: String?) -> MicaInput? {
      t.apply(.message(.prompt(percent: 0, provider: "p", conversation: "c")))
      return t.submit(text, shell: shell)
    }
    #expect(line("$$ls", "2") == .line("$$ls", shell: "2"))
    #expect(line("$ make test", "!") == .line("$ make test", shell: "!"))
    #expect(line("$ ls", "1") == .line("$ ls"), "shell 1 is the default: none named")
    #expect(line("$ ls", nil) == .line("$ ls"))
    #expect(line("tidy this", "2") == .line("tidy this"), "a message names no shell")
    #expect(line("/provider glm", "2") == .line("/provider glm"))
    #expect(MicaInput.line("$$ls", shell: "2").wireLine == #"{"shell":"2","text":"$$ls","type":"line"}"#)
    #expect(MicaInput.line("$ ls").wireLine == #"{"text":"$ ls","type":"line"}"#)
  }

  @MainActor
  @Test func aDollarLineForAnAsleepAgentRunsInTheChosenShell() throws {
    func woken(_ text: String, _ shell: String?) -> MicaInput? {
      let t = MicaTranscript()
      t.started()
      t.asleep()
      return t.submit(text, shell: shell)
    }
    #expect(woken("$ ls", "2") == .line("$ ls", shell: "2"), "ran in shell 1 before the fix")
    #expect(woken("$$ls", "!") == .line("$$ls", shell: "!"))
    #expect(woken("$ ls", "1") == .line("$ ls"))
    #expect(woken("$ ls", nil) == .line("$ ls"))
    #expect(woken("tidy this", "2") == .line("tidy this"), "a message names no shell")
    #expect(woken("   ", "2") == nil, "an empty line wakes nothing")
  }

  // The transcript's rows

  @MainActor
  @Test func aDollarLineGetsARowThatLeadsToItsCommand() throws {
    let t = MicaTranscript()
    t.started()
    t.apply(shell: .command(shell: "2", id: "h3", command: "ls", origin: .human, call: nil))
    let row = try #require(t.entries.last)
    #expect(row.content == .shell(command: "ls", shared: false, output: "", code: nil))
    #expect(t.shellRun(forEntry: row.id)?.shell == "2")
    #expect(t.shellRun(forEntry: row.id)?.isRunning == true)
    t.apply(shell: .output(shell: "2", data: Data("a.md\r\n".utf8)))
    #expect(t.entries.count == 1, "the output is the terminal's")
    t.apply(shell: .done(shell: "2", id: "h3", status: 0, durationMs: 12, cwd: "."))
    #expect(t.entries.last?.content == .shell(command: "ls", shared: false, output: "", code: 0))
    #expect(t.shellRun(forEntry: row.id)?.status == 0)
    #expect(t.shellRun(forEntry: row.id)?.durationMs == 12)

    // A `$$` line's: MICA files it, live, after it ran: drawn once.
    t.apply(shell: .command(shell: "1", id: "h4", command: "cd docs", origin: .humanShared, call: nil))
    t.apply(shell: .done(shell: "1", id: "h4", status: 0, durationMs: 4, cwd: "docs"))
    let count = t.entries.count
    #expect(t.entries.last?.content == .shell(command: "cd docs", shared: true, output: "", code: 0))
    let filed = try #require(
      MicaMessage(
        line:
          #"{"type":"entry","entry":{"kind":"shell","seq":9,"at":"","command":"cd docs","output":"","code":0,"shared":true}}"#
      ))
    t.apply(.message(filed))
    #expect(t.entries.count == count)
  }

  @MainActor
  @Test func theAgentsCommandJoinsItsCallsRow() throws {
    let t = MicaTranscript()
    t.started()
    let banner = MicaMessage.toolBanner(
      name: "RUN SHELL", args: "cargo build", attention: .plain, call: "toolu_01S")
    t.apply(.message(banner))
    let row = try #require(t.entries.last)
    t.apply(
      shell: .command(shell: "1", id: "h2", command: "cargo build", origin: .agent, call: "toolu_01S"))
    #expect(t.entries.count == 1, "no row of its own: the call's is it")
    #expect(t.shellRun(forEntry: row.id)?.id == "h2")
    t.apply(shell: .done(shell: "1", id: "h2", status: 130, durationMs: 41200, cwd: "docs"))
    #expect(t.shellRun(forEntry: row.id)?.status == 130)

    // A command that comes before its call's banner waits for it.
    t.apply(shell: .command(shell: "2", id: "h5", command: "make", origin: .agent, call: "toolu_02"))
    t.apply(shell: .done(shell: "2", id: "h5", status: 0, durationMs: 900, cwd: "."))
    t.apply(
      .message(.toolBanner(name: "RUN SHELL", args: "make", attention: .plain, call: "toolu_02")))
    let later = try #require(t.entries.last)
    #expect(t.shellRun(forEntry: later.id)?.shell == "2")
    #expect(t.shellRun(forEntry: later.id)?.status == 0)
    t.clear()
    #expect(t.shellRuns.isEmpty)
  }
}
