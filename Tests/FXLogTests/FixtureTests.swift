import Foundation
import Testing

@testable import FXLog

/// The fixture in `Fixtures/` is a copy of `microprotocol-log`'s own (`tests/fixture/`): the line,
/// the file names, the rotation rule and the 30-day sweep.
@Suite struct FixtureTests {
  private func fixture(_ name: String) throws -> [String: Any] {
    let url = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
    return try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
  }

  private func time(_ c: [String: Any]) throws -> LogTime {
    try #require(LogTime(iso: c["time"] as! String))
  }

  private func line(_ c: [String: Any], text: String) throws -> String {
    let level = try #require(LogLevel(word: c["level"] as! String))
    return LogLine.format(
      time: try time(c), level: level, pid: c["pid"] as! Int, agent: c["agent"] as? String,
      target: c["target"] as! String, text: text)
  }

  @Test func theLinesAreTheFixtures() throws {
    let cases = try #require(fixture("lines.json")["lines"] as? [[String: Any]])
    #expect(!cases.isEmpty)
    for c in cases {
      #expect(try line(c, text: c["text"] as! String) == (c["line"] as! String))
    }
  }

  @Test func aLongLineIsCutAsTheFixtureSays() throws {
    let cases = try #require(fixture("lines.json")["cut"] as? [[String: Any]])
    #expect(cases.count >= 2, "the multibyte case is there too")
    for c in cases {
      let text = String(repeating: c["text_char"] as! String, count: c["text_count"] as! Int)
      let got = try line(c, text: text)
      #expect(got.utf8.count == (c["len"] as! Int))
      #expect(got.utf8.count <= LogLine.maxBytes)
      #expect(got.hasSuffix(c["ends_with"] as! String))
    }
  }

  @Test func theNamesAreTheFixtures() throws {
    for c in try #require(fixture("files.json")["names"] as? [[String: Any]]) {
      let name = c["name"] as! String
      #expect(LogFileStamp.fileName(for: try time(c)) == name)
      #expect(LogFileStamp(fileName: name) != nil)
    }
  }

  @Test func theRotationRuleIsTheFixtures() throws {
    let f = try fixture("files.json")
    #expect(f["max_bytes"] as? Int == LogWriter.maxFileBytes)
    for c in try #require(f["rotation"] as? [[String: Any]]) {
      let now = try #require(LogTime(iso: c["now"] as! String))
      let got = LogFileStamp.mustRotate(
        LogFileStamp(fileName: c["file"] as! String), size: c["size"] as! Int, now: now.epoch,
        maxBytes: LogWriter.maxFileBytes)
      #expect(got == (c["rotate"] as! Bool), "\(c)")
    }
  }

  @Test func theSweepIsTheFixtures() throws {
    let s = try #require(fixture("files.json")["sweep"] as? [String: Any])
    let now = try #require(LogTime(iso: s["now"] as! String))
    #expect(LogFileStamp.expired(s["files"] as! [String], at: now.epoch) == (s["deleted"] as! [String]))
  }

  /// `keep_since` is the text of a `KEEP-SINCE` file (or null for none), so each reader is tested on its parse.
  @Test func theKeepSinceSweepIsTheFixtures() throws {
    let cases = try #require(fixture("files.json")["sweep_keep"] as? [[String: Any]])
    #expect(cases.count >= 8, "every case of the fixture is read")
    for c in cases {
      let now = try #require(LogTime(iso: c["now"] as! String))
      let keep = LogFileStamp.keepSince(text: c["keep_since"] as? String)
      let got = LogFileStamp.expired(c["files"] as! [String], at: now.epoch, keepSince: keep)
      #expect(got == (c["deleted"] as! [String]), "\(c["note"] as? String ?? "")")
    }
  }
}
