import Foundation
import Testing

@testable import NanoChat


@Suite("Nano store")
struct NanoStoreTests {
  /// A store in a fresh directory that does not exist yet.
  private func makeStore() -> NanoStore {
    NanoStore(
      directory: FileManager.default.temporaryDirectory
        .appendingPathComponent("nano-store-\(UUID().uuidString)", isDirectory: true))
  }

  private func cleanUp(_ store: NanoStore) {
    try? FileManager.default.removeItem(at: store.directory)
  }

  private func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: 1_700_000_000 + seconds) }

  private func conversation(_ id: String, lastActivity: Double, text: String = "Hello") -> NanoConversation {
    NanoConversation(
      id: id, providerID: "p1", model: "m1", created: at(0),
      messages: [.user(text, created: at(lastActivity))])
  }

  private func fileNames(_ store: NanoStore) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: store.directory.path).sorted()
  }

  @Test func aConversationRoundTrips() throws {
    let store = makeStore()
    defer { cleanUp(store) }
    let original = NanoConversation(
      id: "abc-123", providerID: "anthropic-1", model: "claude-test", created: at(0),
      system: "Be brief.",
      messages: [
        .user("Hi", created: at(1)),
        NanoMessage(
          role: .assistant, text: "Hello, wor", created: at(2), cutOff: true,
          stopReason: nil, usage: NanoUsage(inputTokens: 5, outputTokens: 2)),
        NanoMessage(
          role: .assistant, text: "Done", created: at(3), stopReason: .endTurn),
      ])
    try store.save(original)
    let loaded = try store.load(id: "abc-123")
    #expect(loaded == original)
    #expect(loaded.messages[1].cutOff)
  }

  @Test func theFileHoldsTheProviderIdAndNoKey() throws {
    let store = makeStore()
    defer { cleanUp(store) }
    try store.save(conversation("one", lastActivity: 1))
    let data = try Data(contentsOf: store.directory.appendingPathComponent("one.json"))
    let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(json["providerID"] as? String == "p1")
    #expect(json["model"] as? String == "m1")
    #expect(json["created"] != nil)
    #expect(json["messages"] != nil)
    let text = String(decoding: data, as: UTF8.self).lowercased()
    #expect(!text.contains("apikey"))
    #expect(!text.contains("api_key"))
  }

  @Test func aSaveReplacesTheFileAndLeavesNoTempFile() throws {
    let store = makeStore()
    defer { cleanUp(store) }
    var value = conversation("one", lastActivity: 1)
    try store.save(value)
    value.messages.append(.user("More", created: at(2)))
    try store.save(value)
    #expect(try fileNames(store) == ["one.json"])
    #expect(try store.load(id: "one").messages.count == 2)
  }

  @Test func aLeftoverTempFileAndAStrayFileAreNotConversations() throws {
    let store = makeStore()
    defer { cleanUp(store) }
    try store.save(conversation("one", lastActivity: 1))
    let directory = store.directory
    try Data("{".utf8).write(to: directory.appendingPathComponent(".two.json.tmp-1234"))
    try Data("not json".utf8).write(to: directory.appendingPathComponent("two.json.tmp-5678"))
    try Data("not json".utf8).write(to: directory.appendingPathComponent("broken.json"))
    try Data("hello".utf8).write(to: directory.appendingPathComponent("notes.txt"))
    #expect(try store.list().map(\.id) == ["one"])
  }

  @Test func theListIsNewestActivityFirst() throws {
    let store = makeStore()
    defer { cleanUp(store) }
    try store.save(conversation("old", lastActivity: 10))
    try store.save(conversation("newest", lastActivity: 300))
    try store.save(conversation("middle", lastActivity: 100))
    let summaries = try store.list()
    #expect(summaries.map(\.id) == ["newest", "middle", "old"])
    #expect(summaries[0].lastActivity == at(300))
    #expect(summaries[0].messageCount == 1)
    #expect(summaries[0].providerID == "p1")
    #expect(summaries[0].model == "m1")
  }

  @Test func anAnswerMovesAConversationToTheTop() throws {
    let store = makeStore()
    defer { cleanUp(store) }
    var first = conversation("first", lastActivity: 10)
    try store.save(first)
    try store.save(conversation("second", lastActivity: 20))
    #expect(try store.list().map(\.id) == ["second", "first"])
    first.messages.append(NanoMessage(role: .assistant, text: "Hi", created: at(30)))
    try store.save(first)
    #expect(try store.list().map(\.id) == ["first", "second"])
  }

  @Test func theListOfAMissingDirectoryIsEmpty() throws {
    let store = makeStore()
    #expect(try store.list().isEmpty)
  }

  @Test func deleteRemovesTheFile() throws {
    let store = makeStore()
    defer { cleanUp(store) }
    try store.save(conversation("one", lastActivity: 1))
    try store.save(conversation("two", lastActivity: 2))
    try store.delete(id: "one")
    #expect(try store.list().map(\.id) == ["two"])
    // Deleting what is not there is not an error.
    try store.delete(id: "one")
  }

  @Test func loadingWhatIsNotThereOrNotAConversationFails() throws {
    let store = makeStore()
    defer { cleanUp(store) }
    #expect(throws: NanoStoreError.notFound("nope")) { try store.load(id: "nope") }
    try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
    try Data("not json".utf8).write(to: store.directory.appendingPathComponent("bad.json"))
    #expect(throws: NanoStoreError.unreadable("bad")) { try store.load(id: "bad") }
  }

  @Test(arguments: ["", "../escape", "a/b", "a.b", "with space", ".hidden"])
  func anIdThatIsNotAFileNameIsRefused(_ id: String) {
    let store = makeStore()
    #expect(throws: NanoStoreError.invalidID(id)) {
      try store.save(NanoConversation(id: id, providerID: "p", model: "m"))
    }
    #expect(throws: NanoStoreError.invalidID(id)) { try store.load(id: id) }
    #expect(throws: NanoStoreError.invalidID(id)) { try store.delete(id: id) }
    #expect(!FileManager.default.fileExists(atPath: store.directory.path))
  }

  @Test func theGeneratedIdIsAValidFileName() {
    #expect(NanoStore.isValidID(NanoConversation(providerID: "p", model: "m").id))
  }
}
