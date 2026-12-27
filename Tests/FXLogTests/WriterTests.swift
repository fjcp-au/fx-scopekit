import Foundation
import Testing

@testable import FXLog

@Suite struct LevelAndTimeTests {
  @Test func theWordsRoundTripAndSortBySeverity() {
    for l in LogLevel.allCases { #expect(LogLevel(word: l.word) == l) }
    #expect(LogLevel.allCases.map(\.word) == ["trace", "debug", "info", "warning", "error", "critical"])
    #expect(LogLevel.trace < .debug && LogLevel.warning < .error && LogLevel.error < .critical)
    #expect(LogLevel.default == .info)
    #expect(LogLevel(word: " WARNING ") == .warning)
    #expect(LogLevel(word: "loud") == nil)
  }

  @Test func aTimeIsReadAndWrittenInItsOwnOffset() throws {
    let t = try #require(LogTime(iso: "2026-12-05T00:12:03.481+08:00"))
    #expect(t.isoMillis == "2026-12-05T00:12:03.481+08:00")
    #expect(t.stamp == "2026-12-05-001203+0800")
    #expect(t.millis == 481 && t.offset == 28_800)
    // the same instant in another offset
    let u = LogTime(epoch: t.epoch, millis: 481, offset: 11 * 3600)
    #expect(u.isoMillis == "2026-12-05T03:12:03.481+11:00")
    let n = try #require(LogTime(iso: "2026-12-04T09:12:03-05:00"))
    #expect(n.isoMillis == "2026-12-04T09:12:03.000-05:00")
    #expect(LogTime(iso: "yesterday") == nil)
    #expect(LogTime(iso: "2026x12x05T00x12x03+08:00") == nil)
  }

  @Test func theCalendarHoldsAcrossLeapDaysAndBeforeTheEpoch() {
    #expect(LogTime(epoch: 951_782_400, offset: 0).isoMillis == "2000-02-29T00:00:00.000+00:00")
    #expect(LogTime(epoch: -1, offset: 0).isoMillis == "1969-12-31T23:59:59.000+00:00")
    #expect(LogFileStamp(fileName: "2026-02-29-000000+0800.log") == nil)
  }

  @Test func whatIsNotALogFilesNameDoesNotParse() {
    for n in [
      "current.log", ".rotate.lock", "notes.txt", "2026-13-99-000000+0800.log", "2026-12-05-000012+0800",
      "2026-12-05-000012+0800.txt",
    ] {
      #expect(LogFileStamp(fileName: n) == nil, "\(n)")
    }
    #expect(LogFileStamp(fileName: "2026-12-05-000012+0800.log")?.offset == 28_800)
  }

  @Test func midnightIsInTheFilesOwnOffset() throws {
    let a = try #require(LogFileStamp(fileName: "2026-12-04-231500+0800.log"))
    #expect(a.nextMidnight == a.start + 45 * 60)
    let b = try #require(LogFileStamp(fileName: "2026-12-04-100000+1100.log"))
    #expect(b.nextMidnight == b.start + 14 * 3600)
    let c = try #require(LogFileStamp(fileName: "2026-12-05-000000+0800.log"))
    #expect(c.nextMidnight == c.start + 86_400)
    let d = try #require(LogFileStamp(fileName: "2026-12-04-190000-0500.log"))
    #expect(d.offset == -5 * 3600)
    #expect(d.nextMidnight == d.start + 5 * 3600)
  }

  @Test func aLineBreakAndACarriageReturnAreEscaped() throws {
    let t = try #require(LogTime(iso: "2026-12-05T00:12:03.481+08:00"))
    let l = LogLine.format(time: t, level: .warning, pid: 5, agent: nil, target: "child", text: "a\r\nb\rc\n")
    #expect(l.hasSuffix("child: a\\r\\nb\\rc\\n"))
    #expect(!l.contains("\r") && !l.contains("\n"))
  }

  @Test func aLineAtTheLimitIsNotCut() throws {
    let t = try #require(LogTime(iso: "2026-12-05T00:12:03.481+08:00"))
    let head = LogLine.format(time: t, level: .info, pid: 1, agent: nil, target: "hub", text: "").utf8.count
    let l = LogLine.format(
      time: t, level: .info, pid: 1, agent: nil, target: "hub",
      text: String(repeating: "b", count: LogLine.maxBytes - head))
    #expect(l.utf8.count == LogLine.maxBytes)
    #expect(!l.contains("(cut"))
  }
}

@Suite struct WriterTests {
  private func folder() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("fxlog-\(UUID().uuidString)")
    return root.appendingPathComponent("logs").appendingPathComponent("fx-test")
  }

  private func at(_ stamp: String) throws -> LogTime {
    let s = try #require(LogFileStamp(fileName: stamp + ".log"))
    return LogTime(epoch: s.start, millis: 0, offset: s.offset)
  }

  private func logs(_ dir: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: dir.path)
      .filter { LogFileStamp(fileName: $0) != nil }.sorted()
  }

  private func lines(_ dir: URL, _ name: String) throws -> [String] {
    try String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)
      .split(separator: "\n").map(String.init)
  }

  private func target(_ dir: URL) throws -> String {
    try FileManager.default.destinationOfSymbolicLink(atPath: dir.appendingPathComponent("current.log").path)
  }

  private func mode(_ url: URL) throws -> Int {
    let a = try FileManager.default.attributesOfItem(atPath: url.path)
    return (a[.posixPermissions] as! Int) & 0o777
  }

  @Test func theFirstLineMakesTheFolderTheFileAndTheLink() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent().deletingLastPathComponent()) }
    let w = LogWriter(directory: dir)
    #expect(!FileManager.default.fileExists(atPath: dir.path), "nothing is made before the first line")
    try w.writeLine("one", at: try at("2026-12-05-000012+0800"))
    try w.writeLine("two", at: try at("2026-12-05-000013+0800"))
    #expect(try logs(dir) == ["2026-12-05-000012+0800.log"])
    #expect(try target(dir) == "2026-12-05-000012+0800.log")
    #expect(try lines(dir, "current.log") == ["one", "two"])
    #expect(try mode(dir) == 0o700)
    #expect(try mode(dir.appendingPathComponent("2026-12-05-000012+0800.log")) == 0o600)
  }

  @Test func aNewFileStartsAtMidnight() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent().deletingLastPathComponent()) }
    let w = LogWriter(directory: dir)
    try w.writeLine("before", at: try at("2026-12-04-235900+0800"))
    try w.writeLine("still before", at: try at("2026-12-04-235959+0800"))
    try w.writeLine("after", at: try at("2026-12-05-000000+0800"))
    #expect(try logs(dir) == ["2026-12-04-235900+0800.log", "2026-12-05-000000+0800.log"])
    #expect(try lines(dir, "2026-12-04-235900+0800.log") == ["before", "still before"])
    #expect(try target(dir) == "2026-12-05-000000+0800.log")
    #expect(try lines(dir, "current.log") == ["after"])
  }

  @Test func midnightIsTheFilesOwnNotTheWriters() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent().deletingLastPathComponent()) }
    try LogWriter(directory: dir).writeLine("home", at: try at("2026-12-04-100000+1100"))
    let away = LogWriter(directory: dir)
    try away.writeLine("away, same file", at: try at("2026-12-04-205959+0800"))
    #expect(try logs(dir) == ["2026-12-04-100000+1100.log"])
    try away.writeLine("away, new file", at: try at("2026-12-04-210000+0800"))
    #expect(try logs(dir) == ["2026-12-04-100000+1100.log", "2026-12-04-210000+0800.log"])
    #expect(try lines(dir, "2026-12-04-100000+1100.log") == ["home", "away, same file"])
    #expect(try lines(dir, "current.log") == ["away, new file"])
  }

  @Test func aFileAtItsSizeIsFollowedByANewOne() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent().deletingLastPathComponent()) }
    let w = LogWriter(directory: dir, maxBytes: 30)
    try w.writeLine(String(repeating: "a", count: 20), at: try at("2026-12-05-100000+0800"))
    try w.writeLine(String(repeating: "b", count: 20), at: try at("2026-12-05-100001+0800"))
    try w.writeLine(String(repeating: "c", count: 20), at: try at("2026-12-05-100002+0800"))
    #expect(try logs(dir) == ["2026-12-05-100000+0800.log", "2026-12-05-100002+0800.log"])
    #expect(try lines(dir, "current.log").count == 1)
  }

  @Test func aWriterFollowsAnotherWritersRotation() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent().deletingLastPathComponent()) }
    let a = LogWriter(directory: dir)
    let b = LogWriter(directory: dir)
    try a.writeLine("a1", at: try at("2026-12-04-235950+0800"))
    try b.writeLine("b1", at: try at("2026-12-04-235951+0800"))
    try a.writeLine("a2", at: try at("2026-12-05-000001+0800"))
    try b.writeLine("b2", at: try at("2026-12-05-000002+0800"))
    #expect(try logs(dir) == ["2026-12-04-235950+0800.log", "2026-12-05-000001+0800.log"])
    #expect(try lines(dir, "2026-12-04-235950+0800.log") == ["a1", "b1"])
    #expect(try lines(dir, "current.log") == ["a2", "b2"])
  }

  @Test func manyWritersAcrossMidnightMakeOneNewFileAndLoseNoLine() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent().deletingLastPathComponent()) }
    let base = try #require(LogFileStamp(fileName: "2026-12-04-235950+0800.log")).start
    DispatchQueue.concurrentPerform(iterations: 8) { t in
      let w = LogWriter(directory: dir)
      for i in 0..<40 {
        try? w.writeLine("t\(t) i\(i)", at: LogTime(epoch: base + i, millis: 0, offset: 8 * 3600))
      }
    }
    let names = try logs(dir)
    #expect(names.count == 2, "\(names)")
    #expect(try names.map { try lines(dir, $0).count }.reduce(0, +) == 8 * 40)
  }

  @Test func aNewFileDeletesTheFilesOlderThanThirtyDays() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent().deletingLastPathComponent()) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for n in ["2026-10-01-000000+0800.log", "2026-12-01-000000+0800.log", "notes.txt"] {
      try "x\n".write(to: dir.appendingPathComponent(n), atomically: true, encoding: .utf8)
    }
    try LogWriter(directory: dir).writeLine("new", at: try at("2026-12-05-000012+0800"))
    #expect(try logs(dir) == ["2026-12-01-000000+0800.log", "2026-12-05-000012+0800.log"])
    #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("notes.txt").path))
  }

  @Test func aRemovedLinkIsMadeAgain() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent().deletingLastPathComponent()) }
    let w = LogWriter(directory: dir)
    try w.writeLine("one", at: try at("2026-12-05-100000+0800"))
    try FileManager.default.removeItem(at: dir.appendingPathComponent("current.log"))
    try w.writeLine("two", at: try at("2026-12-05-100005+0800"))
    #expect(try target(dir) == "2026-12-05-100005+0800.log")
    #expect(try lines(dir, "current.log") == ["two"])
  }

  @Test func aFolderThatCannotBeMadeIsAnErrorForTheCallerToDrop() throws {
    let w = LogWriter(directory: URL(fileURLWithPath: "/proc-none/never/logs"))
    #expect(throws: LogWriteError.self) { try w.writeLine("x", at: try at("2026-12-05-100000+0800")) }
  }
}
