import Foundation
import Testing

@testable import FXLog

/// `KEEP-SINCE` (item 003946): the sweep keeps every log file whose next midnight, in its own
/// offset, is after the time in the file; no file or one that doesn't parse is the 30-day rule.
@Suite struct KeepSinceTests {
  private func epoch(_ stamp: String) throws -> Int {
    try #require(LogFileStamp(fileName: stamp + ".log")).start
  }

  /// Four files, all older than 30 days at `now`.
  private let files = [
    "2026-12-05-000012+0800.log", "2026-12-06-000000+0800.log", "2026-12-07-000000+0800.log",
    "2026-12-06-000000+1100.log",
  ]
  private let now = "2027-02-01-000000+0800"

  private func expired(keep text: String?) throws -> [String] {
    LogFileStamp.expired(files, at: try epoch(now), keepSince: LogFileStamp.keepSince(text: text))
  }

  @Test func noTimeIsTheThirtyDayRule() throws {
    #expect(try expired(keep: nil) == files)
    #expect(try expired(keep: "") == files)
    #expect(try expired(keep: "  \n") == files)
    #expect(try expired(keep: "yesterday") == files, "unparseable is absent")
    #expect(try expired(keep: "2026-12-06-000000") == files, "no offset is unparseable")
    #expect(LogFileStamp.expired(files, at: try epoch(now)) == files)
  }

  @Test func theTextIsOneLineTrimmed() throws {
    let want = try epoch("2026-12-06-000000+0800")
    #expect(LogFileStamp.keepSince(text: "2026-12-06-000000+0800") == want)
    #expect(LogFileStamp.keepSince(text: "2026-12-06-000000+0800\n") == want)
    #expect(LogFileStamp.keepSince(text: "  2026-12-06-000000+0800 \n\n") == want)
    #expect(LogFileStamp.keepSince(text: "2026-12-06-000000+0800\n2026-12-07-000000+0800") == nil, "two lines")
    #expect(LogFileStamp.keepSince(text: "2026-12-06-000000+0800.log") == nil, "a file name, not a stamp")
  }

  @Test func aFileWhoseDayEndsAfterTheTimeIsKept() throws {
    // Time = 2026-12-06 00:00 +0800: the 5th ends at that time (goes); the 6th and 7th end after it (stay).
    // The +1100 file of the 6th ends at 2026-12-06 13:00 UTC, so after it too.
    let got = try expired(keep: "2026-12-06-000000+0800")
    #expect(got == ["2026-12-05-000012+0800.log"])
  }

  @Test func aFileEndingExactlyAtTheTimeGoes() throws {
    // The 5th and the +0800 6th end at or before it; the +1100 6th ends at 2026-12-06 13:00 UTC,
    // before the time (2026-12-06 16:00 UTC), so it goes too; the 7th ends after it.
    let got = try expired(keep: "2026-12-07-000000+0800")
    #expect(got == ["2026-12-05-000012+0800.log", "2026-12-06-000000+0800.log", "2026-12-06-000000+1100.log"])
  }

  @Test func aTimeBeforeEveryFileKeepsAll() throws {
    #expect(try expired(keep: "2026-01-01-000000+0800").isEmpty)
  }

  @Test func aTimeAfterEveryFileIsTheThirtyDayRule() throws {
    #expect(try expired(keep: "2027-01-01-000000+0800") == files)
  }

  @Test func theOffsetsAreComparedAsInstantsNotNames() throws {
    // The time is 2026-12-06 23:00 UTC. The 5th (+0800) ends at 2026-12-05 16:00 UTC, the +0800 6th at
    // 2026-12-06 16:00 UTC and the +1100 6th at 2026-12-06 13:00 UTC: all before it. The 7th ends after it.
    let got = try expired(keep: "2026-12-07-100000+1100")
    #expect(got == ["2026-12-05-000012+0800.log", "2026-12-06-000000+0800.log", "2026-12-06-000000+1100.log"])
  }

  @Test func aFileNotOlderThanThirtyDaysIsNeverDeleted() throws {
    let young = ["2027-01-20-000000+0800.log"]
    #expect(LogFileStamp.expired(young, at: try epoch(now), keepSince: nil).isEmpty)
    #expect(LogFileStamp.expired(young, at: try epoch(now), keepSince: try epoch("2030-01-01-000000+0800")).isEmpty)
  }

  // The writer reads `KEEP-SINCE` in the parent of its folder.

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

  private func sweep(keep text: String?) throws -> [String] {
    let dir = try folder()
    let root = dir.deletingLastPathComponent().deletingLastPathComponent()
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for n in files { try "x\n".write(to: dir.appendingPathComponent(n), atomically: true, encoding: .utf8) }
    if let text {
      try text.write(
        to: dir.deletingLastPathComponent().appendingPathComponent("KEEP-SINCE"), atomically: true, encoding: .utf8)
    }
    try LogWriter(directory: dir).writeLine("new", at: try at(now))
    return try logs(dir)
  }

  @Test func theWriterKeepsWhatTheFileHolds() throws {
    let kept = try sweep(keep: "2026-12-06-000000+0800\n")
    #expect(kept.contains("2026-12-06-000000+0800.log"))
    #expect(kept.contains("2026-12-07-000000+0800.log"))
    #expect(kept.contains("2026-12-06-000000+1100.log"))
    #expect(!kept.contains("2026-12-05-000012+0800.log"))
    #expect(kept.contains("2027-02-01-000000+0800.log"), "the new file stays")
  }

  @Test func theWriterWithNoFileOrABadOneSweepsAsBefore() throws {
    #expect(try sweep(keep: nil) == ["2027-02-01-000000+0800.log"])
    #expect(try sweep(keep: "not a time") == ["2027-02-01-000000+0800.log"])
  }

  @Test func aTimeSetAfterwardsIsReadAtTheNextSweep() throws {
    let dir = try folder()
    let root = dir.deletingLastPathComponent().deletingLastPathComponent()
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let writer = LogWriter(directory: dir)
    try writer.writeLine("a", at: try at("2026-12-05-000012+0800"))
    try writer.writeLine("b", at: try at("2026-12-06-000012+0800"))
    try "2026-12-05-000000+0800".write(
      to: dir.deletingLastPathComponent().appendingPathComponent("KEEP-SINCE"), atomically: true, encoding: .utf8)
    // the next rotation, 40 days on: the files end after the time, so both are kept
    try writer.writeLine("c", at: try at("2027-01-15-000000+0800"))
    #expect(try logs(dir).count == 3)
    try FileManager.default.removeItem(at: dir.deletingLastPathComponent().appendingPathComponent("KEEP-SINCE"))
    try writer.writeLine("d", at: try at("2027-01-16-000000+0800"))
    #expect(try logs(dir) == ["2027-01-15-000000+0800.log", "2027-01-16-000000+0800.log"])
  }
}
