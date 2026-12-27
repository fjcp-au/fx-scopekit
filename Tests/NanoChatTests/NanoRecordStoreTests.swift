import Foundation
import Testing

@testable import NanoChat


/// A provider client that answers from a script and remembers what it was sent.
private final class ScriptedClient: NanoProviderClient, @unchecked Sendable {
  let provider = NanoProvider(id: "p1", name: "Test", kind: .anthropic)
  private let lock = NSLock()
  private var replies: [[NanoStreamEvent]]
  private var failure: NanoError?
  private(set) var sent: [NanoConversation] = []

  init(_ replies: [[NanoStreamEvent]], failure: NanoError? = nil) {
    self.replies = replies
    self.failure = failure
  }

  func stream(
    _ conversation: NanoConversation, apiKey: String?, options: NanoOptions
  ) -> AsyncThrowingStream<NanoStreamEvent, Error> {
    lock.lock()
    sent.append(conversation)
    let events = replies.isEmpty ? [] : replies.removeFirst()
    let failure = self.failure
    lock.unlock()
    return AsyncThrowingStream { continuation in
      for event in events { continuation.yield(event) }
      continuation.finish(throwing: failure)
    }
  }

  func models(apiKey: String?) async throws -> [NanoModel] { [] }
}


@Suite("Nano record store")
struct NanoRecordStoreTests {
  /// The clock ticks one second at each reading, from a fixed start.
  private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var now = Date(timeIntervalSince1970: 1_700_000_000)
    func tick() -> Date {
      lock.lock()
      defer { lock.unlock() }
      now = now.addingTimeInterval(1)
      return now
    }
  }

  private let perth = TimeZone(identifier: "Australia/Perth")!

  private func makeStore() -> NanoRecordStore {
    let clock = Clock()
    return NanoRecordStore(
      directory: FileManager.default.temporaryDirectory
        .appendingPathComponent("nano-record-\(UUID().uuidString)", isDirectory: true),
      timeZone: perth, clock: { clock.tick() })
  }

  private func cleanUp(_ store: NanoRecordStore) {
    try? FileManager.default.removeItem(at: store.directory)
  }

  private func newConversation(_ store: NanoRecordStore, id: String = "c1") throws -> NanoConversation {
    let conversation = NanoConversation(
      id: id, providerID: "p1", model: "m1", created: Date(timeIntervalSince1970: 1_700_000_000),
      system: "Be brief.")
    try store.create(conversation)
    return conversation
  }

  private func answer(_ text: String, input: Int? = nil) -> NanoAnswer {
    var answer = NanoAnswer()
    answer.text = text
    answer.stopReason = .endTurn
    if let input { answer.usage = NanoUsage(inputTokens: input, outputTokens: 10) }
    return answer
  }

  private func segmentText(_ store: NanoRecordStore, _ id: String, _ name: String) throws -> String {
    try String(
      contentsOf: store.directory.appendingPathComponent(id).appendingPathComponent("segments")
        .appendingPathComponent(name), encoding: .utf8)
  }

  @Test func aNewConversationHasOneSegmentWithAHeaderOnly() throws {
    let store = makeStore()
    defer { cleanUp(store) }
    _ = try newConversation(store)
    let names = try store.segmentNames(id: "c1")
    #expect(names == ["2023-11-14T221320Z.jsonl"])
    let text = try segmentText(store, "c1", names[0])
    #expect(
      text
        == "{\"format\":\"mica-conversation-segment\",\"version\":1,\"opened\":\"2023-11-15T06:13:20+08:00\",\"previous\":null}\n"
    )
    #expect(try store.isFresh(id: "c1"))
  }

  @Test func entriesGetTheNextSeqAndTheLocalStamp() throws {
    let store = makeStore()
    defer { cleanUp(store) }
    _ = try newConversation(store)
    try store.appendUser(id: "c1", text: "Hi / there", context: "[now: x]")
    try store.appendAssistant(id: "c1", answer: answer("Hello", input: 9200))
    try store.appendNotice(id: "c1", text: "[note]")
    let (_, entries) = try store.current(id: "c1")
    #expect(entries.map(\.seq) == [1, 2, 3])
    #expect(entries.map(\.kind) == ["user", "assistant", "notice"])
    let text = try segmentText(store, "c1", try store.segmentNames(id: "c1")[0])
    #expect(text.contains("\"text\":\"Hi / there\""), "slashes are not escaped")
    #expect(text.contains("+08:00"))
    #expect(text.contains("\"usage\":{\"input\":9200,\"output\":10}"))
    #expect(!(try store.isFresh(id: "c1")))
  }

  @Test func theContextHoldsWordsAndLeavesNoticesOut() throws {
    let store = makeStore()
    defer { cleanUp(store) }
    _ = try newConversation(store)
    try store.appendUser(id: "c1", text: "Hi", context: "[now: x]")
    try store.appendNotice(id: "c1", text: "[note]")
    var cut = answer("Hel")
    cut.cutOff = true
    cut.stopReason = nil
    try store.appendAssistant(id: "c1", answer: cut)
    let conversation = try store.conversation(id: "c1")
    #expect(conversation.system == "Be brief.")
    #expect(conversation.model == "m1")
    #expect(conversation.messages.map(\.text) == ["Hi", "Hel"])
    #expect(conversation.messages[0].context == "[now: x]")
    #expect(conversation.messages[1].cutOff)
  }

  @Test func aRetractWithdrawsAnEarlierEntry() throws {
    let store = makeStore()
    defer { cleanUp(store) }
    _ = try newConversation(store)
    try store.appendUser(id: "c1", text: "lost")
    try store.append(id: "c1", kind: "retract", fields: ["of": 1, "reason": "empty"])
    try store.appendUser(id: "c1", text: "kept")
    #expect(try store.messages(id: "c1").map(\.text) == ["kept"])
  }

  @Test func aTornLastLineIsCutOffAtTheNextAppendWithANotice() throws {
    let store = makeStore()
    defer { cleanUp(store) }
    _ = try newConversation(store)
    try store.appendUser(id: "c1", text: "one")
    let name = try store.segmentNames(id: "c1")[0]
    let url = store.directory.appendingPathComponent("c1/segments").appendingPathComponent(name)
    let handle = try FileHandle(forWritingTo: url)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data("{\"kind\":\"user\",\"seq\":2,\"at\":\"2023".utf8))
    try handle.close()
    #expect(try store.current(id: "c1").entries.count == 1)
    try store.appendUser(id: "c1", text: "two")
    let (_, entries) = try store.current(id: "c1")
    #expect(entries.map(\.kind) == ["user", "notice", "user"])
    #expect(entries.map(\.seq) == [1, 2, 3])
    #expect(try store.messages(id: "c1").map(\.text) == ["one", "two"])
    let text = try segmentText(store, "c1", name)
    #expect(!text.contains("{\"kind\":\"user\",\"seq\":2"), "the torn fragment is gone")
    #expect(text.contains("[dropped an incomplete last entry from \(name) --- the session before"))
    try store.appendUser(id: "c1", text: "three")
    #expect(try store.current(id: "c1").entries.count == 4)
  }

  @Test func aTornLastLineThatEndsInANewlineIsDroppedToo() throws {
    let store = makeStore()
    defer { cleanUp(store) }
    _ = try newConversation(store)
    try store.appendUser(id: "c1", text: "one")
    let name = try store.segmentNames(id: "c1")[0]
    let url = store.directory.appendingPathComponent("c1/segments").appendingPathComponent(name)
    try (try segmentText(store, "c1", name) + "{\"kind\":\"us\n").write(
      to: url, atomically: true, encoding: .utf8)
    #expect(try store.current(id: "c1").entries.count == 1)
    try store.appendUser(id: "c1", text: "two")
    #expect(try store.current(id: "c1").entries.map(\.kind) == ["user", "notice", "user"])
  }

  @Test func aWholeLastLineWithNoNewlineIsDroppedToo() throws {
    let store = makeStore()
    defer { cleanUp(store) }
    _ = try newConversation(store)
    try store.appendUser(id: "c1", text: "one")
    try store.appendUser(id: "c1", text: "two")
    let name = try store.segmentNames(id: "c1")[0]
    let url = store.directory.appendingPathComponent("c1/segments").appendingPathComponent(name)
    let whole = try segmentText(store, "c1", name)
    try String(whole.dropLast()).write(to: url, atomically: true, encoding: .utf8)
    #expect(try store.current(id: "c1").entries.count == 1)
    try store.appendUser(id: "c1", text: "three")
    #expect(try store.current(id: "c1").entries.map(\.kind) == ["user", "notice", "user"])
    #expect(try store.messages(id: "c1").map(\.text) == ["one", "three"])
  }

  @Test func aBadMiddleLineIsRefused() throws {
    let store = makeStore()
    defer { cleanUp(store) }
    _ = try newConversation(store)
    try store.appendUser(id: "c1", text: "one")
    let name = try store.segmentNames(id: "c1")[0]
    let url = store.directory.appendingPathComponent("c1/segments").appendingPathComponent(name)
    let broken = try segmentText(store, "c1", name) + "not json\n{\"kind\":\"user\",\"seq\":3,\"at\":\"2023-11-15T06:13:20+08:00\"}\n"
    try broken.write(to: url, atomically: true, encoding: .utf8)
    #expect(throws: NanoSegmentError.self) { try store.current(id: "c1") }
  }

  @Test func aNewerHeaderVersionAndAMissingDirectoryAreRefused() throws {
    let store = makeStore()
    defer { cleanUp(store) }
    _ = try newConversation(store)
    let name = try store.segmentNames(id: "c1")[0]
    let url = store.directory.appendingPathComponent("c1/segments").appendingPathComponent(name)
    try "{\"format\":\"mica-conversation-segment\",\"version\":3,\"opened\":\"2023-11-15T06:13:20+08:00\",\"previous\":null}\n"
      .write(to: url, atomically: true, encoding: .utf8)
    #expect(throws: NanoSegmentError.newerVersion(file: name, version: 3)) { try store.current(id: "c1") }
    for version in [2, 0, -1] {
      try "{\"format\":\"mica-conversation-segment\",\"version\":\(version),\"opened\":\"2023-11-15T06:13:20+08:00\",\"previous\":null}\n"
        .write(to: url, atomically: true, encoding: .utf8)
      #expect(throws: NanoSegmentError.self) { try store.current(id: "c1") }
    }
    #expect(throws: NanoSegmentError.noSegments("nope")) { try store.current(id: "nope") }
  }

  @Test func aCompactionOpensTheNextSegmentWithTheSummaryAndKeptCopies() throws {
    let store = makeStore()
    defer { cleanUp(store) }
    _ = try newConversation(store)
    try store.appendUser(id: "c1", text: "one")
    try store.appendAssistant(id: "c1", answer: answer("two"))
    try store.appendUser(id: "c1", text: "three")
    try store.appendNotice(id: "c1", text: "[between]")
    try store.appendAssistant(id: "c1", answer: answer("four"))
    let first = try store.segmentNames(id: "c1")[0]
    let second = try store.compact(id: "c1", summary: "They counted.", keepRecent: 2, preTokens: 5000)
    #expect(second > first)
    let (header, entries) = try store.current(id: "c1")
    #expect(header.previous == first)
    #expect(entries.map(\.kind) == ["compaction", "user", "notice", "assistant"])
    #expect(entries.map(\.seq) == [1, 2, 3, 4])
    #expect(entries.map(\.kept) == [false, true, true, true])
    #expect(entries[0].int("kept") == 3, "the count stays a field")
    #expect(entries[0].string("summary") == "They counted.")
    #expect(entries[0].int("pre_tokens") == 5000)
    #expect(entries[0].string("core") == "phone")
    let messages = try store.messages(id: "c1")
    #expect(messages.count == 3)
    #expect(messages[0].role == .user)
    #expect(messages[0].text.hasPrefix("[context compaction:"))
    #expect(messages[0].text.hasSuffix("They counted."))
    #expect(messages.dropFirst().map(\.text) == ["three", "four"])
    // The closed segment is untouched.
    #expect(try store.read(id: "c1", name: first).entries.count == 5)
  }

  @Test func aCompactionNeverKeepsAToolResultWithoutItsCall() {
    let at = Date(timeIntervalSince1970: 1_700_000_000)
    func entry(_ kind: String, _ seq: Int) -> NanoSegmentEntry {
      NanoSegmentEntry(kind: kind, seq: seq, at: at)
    }
    let entries = [
      entry("user", 1), entry("assistant", 2), entry("tool_call", 3), entry("tool_result", 4),
      entry("assistant", 5),
    ]
    #expect(NanoRecordStore.keptTail(of: entries, recent: 2).map(\.seq) == [2, 3, 4, 5])
    // An approval between the call and its result.
    let gated = [
      entry("user", 1), entry("assistant", 2), entry("tool_call", 3), entry("approval", 4),
      entry("tool_result", 5), entry("assistant", 6),
    ]
    #expect(NanoRecordStore.keptTail(of: gated, recent: 2).map(\.seq) == [2, 3, 4, 5, 6])
    #expect(NanoRecordStore.keptTail(of: entries, recent: 0).isEmpty)
    #expect(NanoRecordStore.keptTail(of: entries, recent: 9).map(\.seq) == [1, 2, 3, 4, 5])
  }

  @Test func twoCompactionsInOneSecondGetDifferentNames() throws {
    let fixed = Date(timeIntervalSince1970: 1_700_000_100)
    let store = NanoRecordStore(
      directory: FileManager.default.temporaryDirectory
        .appendingPathComponent("nano-record-\(UUID().uuidString)", isDirectory: true),
      timeZone: perth, clock: { fixed })
    defer { cleanUp(store) }
    _ = try store.create(
      NanoConversation(id: "c1", providerID: "p", model: "m", created: fixed))
    try store.appendUser(id: "c1", text: "a")
    let one = try store.compact(id: "c1", summary: "s1", keepRecent: 0)
    let two = try store.compact(id: "c1", summary: "s2", keepRecent: 0)
    #expect(one != two)
    #expect(try store.segmentNames(id: "c1").count == 3)
    #expect(try store.segmentNames(id: "c1").last == two)
  }

  @Test func theOldStoreMigratesToWordsOnlySegmentsOnce() throws {
    let store = makeStore()
    defer { cleanUp(store) }
    let created = Date(timeIntervalSince1970: 1_700_000_000)
    let old = NanoConversation(
      id: "old-1", providerID: "p1", model: "m1", created: created, system: nil,
      messages: [
        .user("Hi", created: created.addingTimeInterval(1), context: "[now: x]"),
        NanoMessage(
          role: .assistant, text: "Hello", created: created.addingTimeInterval(2),
          stopReason: .endTurn, usage: NanoUsage(inputTokens: 777, outputTokens: 5)),
      ])
    #expect(try store.migrate(old, appVersion: "26.0.0"))
    #expect(!(try store.migrate(old)), "a second run changes nothing")
    let (_, entries) = try store.current(id: "old-1")
    #expect(entries.map(\.kind) == ["session", "user", "assistant"])
    let messages = try store.messages(id: "old-1")
    #expect(messages.map(\.text) == ["Hi", "Hello"])
    #expect(messages[0].context == "[now: x]")
    #expect(messages[1].stopReason == .endTurn)
    #expect(messages[1].usage?.inputTokens == 777, "usage crosses, so the threshold can fire")
    #expect(entries[0].string("mica") == "26.0.0")
    #expect(entries[0].string("core") == "phone")
  }

  @Test func aMigrationCutShortIsRedone() throws {
    let store = makeStore()
    defer { cleanUp(store) }
    let old = NanoConversation(
      id: "old-2", providerID: "p1", model: "m1",
      created: Date(timeIntervalSince1970: 1_700_000_000), messages: [.user("Hi")])
    // What a crash leaves: the folder and a header-only segment, but no meta.json.
    let segments = store.directory.appendingPathComponent("old-2/segments")
    try FileManager.default.createDirectory(at: segments, withIntermediateDirectories: true)
    try "{\"format\":\"mica-conversation-segment\",\"version\":1,\"opened\":\"2023-11-15T06:13:20+08:00\",\"previous\":null}\n"
      .write(
        to: segments.appendingPathComponent("2023-11-14T221320Z.jsonl"), atomically: true,
        encoding: .utf8)
    #expect(try store.migrate(old))
    #expect(try store.messages(id: "old-2").map(\.text) == ["Hi"])
  }

  @Test func aUTCStampKeepsAnOffset() {
    let text = NanoSegmentCoding.stamp(
      Date(timeIntervalSince1970: 1_700_000_000), in: TimeZone(identifier: "UTC")!)
    #expect(text == "2023-11-14T22:13:20+00:00")
  }

  @Test func aCompactionCountOf1ReadsBackAsACountNotACopy() throws {
    let store = makeStore()
    defer { cleanUp(store) }
    _ = try newConversation(store)
    try store.appendUser(id: "c1", text: "one")
    try store.appendAssistant(id: "c1", answer: answer("two"))
    try store.compact(id: "c1", summary: "s", keepRecent: 1)
    let (_, entries) = try store.current(id: "c1")
    #expect(entries[0].kind == "compaction")
    #expect(entries[0].kept == false)
    #expect(entries[0].int("kept") == 1)
    #expect(entries[1].kept)
  }

  @Test func anEntryThisBuildDoesNotKnowIsSkippedByTheContextAndCopiedWhole() throws {
    let store = makeStore()
    defer { cleanUp(store) }
    _ = try newConversation(store)
    try store.append(id: "c1", kind: "future_kind", fields: ["x": ["y": 1], "z": true])
    try store.appendUser(id: "c1", text: "hi")
    #expect(try store.messages(id: "c1").map(\.text) == ["hi"])
    try store.compact(id: "c1", summary: "s", keepRecent: 5)
    let (_, entries) = try store.current(id: "c1")
    let copy = entries.first { $0.kind == "future_kind" }
    #expect(copy?.kept == true)
    #expect(copy?.fields["z"] as? Bool == true)
    #expect((copy?.fields["x"] as? [String: Any])?["y"] as? Int == 1)
  }

  @Test func theThresholdReadsTheLastAnswersInputTokens() throws {
    #expect(!NanoCompactor.needsCompaction(lastInputTokens: nil))
    #expect(!NanoCompactor.needsCompaction(lastInputTokens: 149_999))
    #expect(NanoCompactor.needsCompaction(lastInputTokens: 150_000))
    #expect(NanoCompactor.needsCompaction(lastInputTokens: 10, threshold: 10))
    let store = makeStore()
    defer { cleanUp(store) }
    _ = try newConversation(store)
    try store.appendUser(id: "c1", text: "q")
    try store.appendAssistant(id: "c1", answer: answer("a", input: 1234))
    try store.appendUser(id: "c1", text: "q2")
    #expect(NanoCompactor.lastInputTokens(of: try store.current(id: "c1").entries) == 1234)
  }

  @Test func compactingAsksTheProviderAndOpensTheNextSegment() async throws {
    let store = makeStore()
    defer { cleanUp(store) }
    _ = try newConversation(store)
    try store.appendUser(id: "c1", text: "one")
    try store.appendAssistant(id: "c1", answer: answer("two", input: 4000))
    try store.appendUser(id: "c1", text: "three")
    try store.appendAssistant(id: "c1", answer: answer("four", input: 4100))
    let client = ScriptedClient([[.text(" They counted. "), .finished(.endTurn, nil)]])
    let name = try await NanoCompactor.compact(
      id: "c1", in: store, client: client, apiKey: "k", keepRecent: 2)
    #expect(name != nil)
    #expect(client.sent.count == 1)
    #expect(client.sent[0].messages.count == 5)
    #expect(client.sent[0].messages.last?.text == NanoCompactor.summaryRequest)
    let (_, entries) = try store.current(id: "c1")
    #expect(entries.first?.string("summary") == "They counted.")
    #expect(entries.first?.int("pre_tokens") == 4100)
    #expect(entries.filter(\.kept).count == 2)
  }

  @Test func aFailedOrCutOffSummaryLeavesTheRecordAlone() async throws {
    let store = makeStore()
    defer { cleanUp(store) }
    _ = try newConversation(store)
    try store.appendUser(id: "c1", text: "one")
    try store.appendAssistant(id: "c1", answer: answer("two"))
    let broken = ScriptedClient([[.text("part")]], failure: .network("down"))
    await #expect(throws: NanoError.self) {
      try await NanoCompactor.compact(id: "c1", in: store, client: broken, apiKey: "k")
    }
    let empty = ScriptedClient([[.finished(.endTurn, nil)]])
    await #expect(throws: NanoError.self) {
      try await NanoCompactor.compact(id: "c1", in: store, client: empty, apiKey: "k")
    }
    #expect(try store.segmentNames(id: "c1").count == 1)
  }

  @Test func anEmptyConversationHasNothingToCompact() async throws {
    let store = makeStore()
    defer { cleanUp(store) }
    _ = try newConversation(store)
    let client = ScriptedClient([])
    let name = try await NanoCompactor.compact(id: "c1", in: store, client: client, apiKey: "k")
    #expect(name == nil)
    #expect(client.sent.isEmpty)
  }

  @Test func anUnsafeIDIsRefused() {
    let store = makeStore()
    #expect(throws: NanoStoreError.invalidID("../x")) { try store.current(id: "../x") }
  }
}
