import Foundation
import Testing

@testable import FXLog

@Suite struct LevelChoiceTests {
  @Test func theFlagBeatsTheConfigWhichBeatsTheDefault() throws {
    #expect(try LogLevel.resolve(flag: "debug", config: "error") == .debug)
    #expect(try LogLevel.resolve(flag: nil, config: "error") == .error)
    #expect(try LogLevel.resolve(flag: nil, config: " Warning ") == .warning)
    #expect(try LogLevel.resolve(flag: nil, config: nil) == .info)
  }

  @Test func anUnknownWordIsAnErrorNamingIt() throws {
    #expect(throws: UnknownLogLevel(value: "loud")) { try LogLevel.resolve(flag: "loud", config: "info") }
    #expect(throws: UnknownLogLevel(value: "x")) { try LogLevel.resolve(flag: nil, config: "x") }
    #expect(UnknownLogLevel(value: "loud").description.contains("`loud`"))
    // an empty or blank flag or key is unset
    #expect(try LogLevel.resolve(flag: "", config: "error") == .error)
    #expect(try LogLevel.resolve(flag: "  ", config: nil) == .info)
  }

  @Test func aProgramNameIsCheckedAsInMitp() throws {
    for bad in ["", "a/b", ".hidden", ".."] {
      #expect(throws: InvalidProgramName(value: bad)) { try LogFolder.checked(bad) }
    }
    #expect(try LogFolder.checked("fx-macroscope") == "fx-macroscope")
    #expect(throws: InvalidProgramName.self) {
      try LogFolder.documents(program: "../x", documents: URL(fileURLWithPath: "/d"))
    }
  }

  #if os(macOS)
    @Test func theMacFolderFollowsXDGStateHomeElseTheHome() throws {
      let home = URL(fileURLWithPath: "/Users/me/home", isDirectory: true)
      #expect(
        try LogFolder.mac(program: "fx-macroscope", environment: ["XDG_STATE_HOME": "/x/state"], home: home).path
          == "/x/state/fx-agents/logs/fx-macroscope")
      #expect(
        try LogFolder.mac(program: "fx-nanovisor", environment: [:], home: home).path
          == "/Users/me/home/.local/state/fx-agents/logs/fx-nanovisor")
      #expect(
        try LogFolder.mac(program: "a", environment: ["XDG_STATE_HOME": "relative"], home: home).path
          == "/Users/me/home/.local/state/fx-agents/logs/a")
    }
  #endif

  @Test func theDocumentsFolderIsTheIPhonesFilesVisibleOne() throws {
    #expect(
      try LogFolder.documents(program: "fx-isoscope", documents: URL(fileURLWithPath: "/app/Documents")).path
        == "/app/Documents/logs/fx-isoscope")
  }
}

@Suite struct LoggerTests {
  private func folder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("fxlog-\(UUID().uuidString)")
  }

  private func fixedNow() -> @Sendable () -> Date {
    // 2026-12-05T00:12:03+08:00
    { Date(timeIntervalSince1970: 1_796_400_723) }
  }

  private func current(_ dir: URL) throws -> [String] {
    try String(contentsOf: dir.appendingPathComponent("current.log"), encoding: .utf8)
      .split(separator: "\n").map(String.init)
  }

  @Test func aLineBelowTheLevelIsDroppedAndItsTextNeverBuilt() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let sink = LogSink(directory: dir, level: .warning, pid: 9, now: fixedNow())
    let log = Logger(category: "hub", sink: sink)
    nonisolated(unsafe) var built = 0
    func text(_ s: String) -> String {
      built += 1
      return s
    }
    log.trace(text("t"))
    log.debug(text("d"))
    log.info(text("i"))
    log.warning(text("w"))
    log.error(text("e"))
    sink.flush()
    #expect(built == 2)
    let lines = try current(dir)
    #expect(lines.count == 2)
    #expect(lines[0].hasSuffix(" warning pid 9 hub: w"))
    #expect(lines[1].hasSuffix(" error pid 9 hub: e"))
  }

  @Test func theDefaultLevelIsInfoAndTheAgentIsInTheLine() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let sink = LogSink(directory: dir, agent: "arch/designer", pid: 7, now: fixedNow())
    let log = Logger(category: "nav::level", sink: sink)
    log.debug("no")
    log.info("yes")
    sink.flush()
    let lines = try current(dir)
    #expect(lines.count == 1)
    #expect(lines[0].hasSuffix(" info pid 7 agent arch/designer nav::level: yes"))
    #expect(lines[0].hasPrefix("20"))
  }

  @Test func criticalIsOnDiskWhenItReturns() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let sink = LogSink(directory: dir, level: .error, pid: 1, now: fixedNow())
    let log = Logger(category: "main", sink: sink)
    log.error("before")
    log.critical("about to exit")
    // no flush: critical waited for the queue, which holds the error before it
    let lines = try current(dir)
    #expect(lines.count == 2)
    #expect(lines[1].hasSuffix(" critical pid 1 main: about to exit"))
  }

  @Test func aSinkWithNoFolderWritesNoFile() throws {
    let dir = folder()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let sink = LogSink(directory: nil, subsystem: "au.fjcp.test", pid: 1, now: fixedNow())
    let log = Logger(category: "x", sink: sink)
    log.trace("private copy")
    log.critical("public copy")
    sink.flush()
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
  }
}

/// These share the program's one sink, so they run one after another, the before-start one first.
@Suite(.serialized) struct LogCenterTests {
  @Test func aLoggerBeforeStartWritesNothing() {
    LogCenter.reset()
    #expect(LogCenter.sink == nil)
    Logger(category: "early").info("dropped")
    LogCenter.flush()
    #expect(LogCenter.sink == nil)
  }

  @Test func startSetsTheSinkEveryLoggerUses() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fxlog-\(UUID().uuidString)")
    defer {
      LogCenter.reset()
      try? FileManager.default.removeItem(at: dir)
    }
    let sink = try LogCenter.start(program: "fx-test", level: .info, directory: dir)
    #expect(LogCenter.sink === sink)
    Logger(category: "app").info("started")
    LogCenter.flush()
    let text = try String(contentsOf: dir.appendingPathComponent("current.log"), encoding: .utf8)
    #expect(text.split(separator: "\n").count == 1)
  }

  @Test func aBadProgramNameRefusesToStart() {
    #expect(throws: InvalidProgramName.self) { try LogCenter.start(program: "a/b", directory: nil) }
  }
}
