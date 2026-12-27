import Foundation
import Testing

@testable import NanoChat


@Suite("Nano message context")
struct NanoMessageContextTests {
  private func date(_ iso: String) throws -> Date {
    try #require(ISO8601DateFormatter().date(from: iso))
  }

  private func zone(_ identifier: String) throws -> TimeZone {
    try #require(TimeZone(identifier: identifier))
  }

  // MARK: The builder

  @Test func aMessageWithNoContextIsItsTextAlone() {
    let content = NanoMessage.user("Hi").modelContent
    #expect(content.blocks == ["Hi"])
    #expect(content.text == "Hi")
  }

  @Test func anEmptyContextCountsAsNone() {
    #expect(NanoMessage.user("Hi", context: "").modelContent.blocks == ["Hi"])
  }

  @Test func theContextIsASecondBlockAndJoinsAfterABlankLine() {
    let content = NanoMessage.user("Hi", context: "[now: x]").modelContent
    #expect(content.blocks == ["Hi", "\n<turn-context>\n[now: x]\n</turn-context>"])
    #expect(content.text == "Hi\n\n<turn-context>\n[now: x]\n</turn-context>")
  }

  @Test func theContextSentenceNamesTheBlockAndTheNowLine() {
    #expect(NanoMessage.contextExplanation.contains("`<turn-context>`"))
    #expect(NanoMessage.contextExplanation.contains("[now: …]"))
  }

  // MARK: Storing it

  @Test func contextRoundTripsThroughTheStore() throws {
    let store = NanoStore(
      directory: FileManager.default.temporaryDirectory
        .appendingPathComponent("nano-context-\(UUID().uuidString)", isDirectory: true))
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let original = NanoConversation(
      id: "c1", providerID: "p", model: "m", created: Date(timeIntervalSince1970: 1_700_000_000),
      messages: [.user("Hi", created: Date(timeIntervalSince1970: 1_700_000_001), context: "[now: x]")])
    try store.save(original)
    let loaded = try store.load(id: "c1")
    #expect(loaded == original)
    #expect(loaded.messages[0].context == "[now: x]")
  }

  @Test func aMessageFromBeforeTheFieldDecodesWithNone() throws {
    let json = """
      {"id":"6F2A1C1E-6B0D-4A57-9E55-0C3C0B1B6A10","role":"user","text":"Hi","created":1700000000,"cutOff":false}
      """
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .secondsSince1970
    let message = try decoder.decode(NanoMessage.self, from: Data(json.utf8))
    #expect(message.text == "Hi")
    #expect(message.context == nil)
  }

  @Test func aMessageWithNoContextWritesNoContextKey() throws {
    let data = try JSONEncoder().encode(NanoMessage.user("Hi"))
    let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(json["context"] == nil)
  }

  // MARK: The now line

  @Test func theNowLineIsInTheFormatOfMihasNowLine() throws {
    let instant = try date("2026-11-23T11:48:19Z")
    #expect(
      NanoMessage.nowLine(instant, in: try zone("Australia/Perth")) == "[now: 2026-11-23 19:48:19+08:00 (Mon)]")
  }

  @Test func theOffsetIsTheOneInForceThen() throws {
    let instant = try date("2026-11-23T11:48:19Z")
    #expect(
      NanoMessage.nowLine(instant, in: try zone("Australia/Melbourne"))
        == "[now: 2026-11-23 22:48:19+11:00 (Mon)]")
    #expect(
      NanoMessage.nowLine(instant, in: try zone("Australia/Melbourne")).contains("+11:00"))
    let winter = try date("2026-07-15T02:00:00Z")
    #expect(
      NanoMessage.nowLine(winter, in: try zone("Australia/Melbourne"))
        == "[now: 2026-07-15 12:00:00+10:00 (Wed)]")
  }

  @Test func aNegativeAndAHalfHourOffsetAreWritten() throws {
    let instant = try date("2026-11-23T11:48:19Z")
    #expect(
      NanoMessage.nowLine(instant, in: try zone("America/St_Johns")) == "[now: 2026-11-23 08:18:19-03:30 (Mon)]")
    #expect(
      NanoMessage.nowLine(instant, in: try zone("America/New_York")) == "[now: 2026-11-23 06:48:19-05:00 (Mon)]")
    #expect(NanoMessage.nowLine(instant, in: .gmt) == "[now: 2026-11-23 11:48:19+00:00 (Mon)]")
  }

  @Test func theWeekdayIsTheLocalOne() throws {
    let instant = try date("2026-11-22T20:00:00Z")
    #expect(NanoMessage.nowLine(instant, in: .gmt) == "[now: 2026-11-22 20:00:00+00:00 (Sun)]")
    #expect(
      NanoMessage.nowLine(instant, in: try zone("Australia/Perth")) == "[now: 2026-11-23 04:00:00+08:00 (Mon)]")
  }
}
