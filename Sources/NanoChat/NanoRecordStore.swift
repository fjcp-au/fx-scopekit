import Foundation


/// A phone agent's record on disk, in the format of mitp's `segment-format.md`:
///
/// ```text
/// <directory>/<id>/segments/2026-10-30T041200Z.jsonl   closed by a compaction
/// <directory>/<id>/segments/2026-10-30T063015Z.jsonl   the current segment: the last by name
/// <directory>/<id>/meta.json                           the core, provider, model, created
/// ```
///
/// A compaction closes a segment and opens the next, which starts with the summary and copies of the recent entries. The model's context is built from the current segment only; the older ones are never touched.
///
/// The phone is the one writer, so there is no lock. An append writes one line with one write; a crash leaves a torn last line, which a read drops.
public struct NanoRecordStore: Sendable {
  public let directory: URL
  /// The zone the stamps are written in: the phone's, with its offset.
  public let timeZone: TimeZone
  private let clock: @Sendable () -> Date

  public init(
    directory: URL, timeZone: TimeZone = .current, clock: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.directory = directory
    self.timeZone = timeZone
    self.clock = clock
  }

  /// What `meta.json` holds.
  public struct Meta: Codable, Equatable, Sendable {
    public var core: String
    public var providerID: String
    public var model: String
    public var created: Date
    public var system: String?
  }

  // MARK: Creating and reading

  /// Creates the conversation: a `segments/` directory with one segment holding the header, and `meta.json`.
  @discardableResult
  public func create(_ conversation: NanoConversation) throws -> String {
    let folder = try folderURL(for: conversation.id)
    let manager = FileManager.default
    try manager.createDirectory(
      at: folder.appendingPathComponent("segments"), withIntermediateDirectories: true)
    try writeMeta(conversation, in: folder)
    return try openSegment(id: conversation.id, previous: nil, opened: conversation.created)
  }

  public func meta(id: String) throws -> Meta {
    let url = try folderURL(for: id).appendingPathComponent("meta.json")
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .secondsSince1970
    guard let data = try? Data(contentsOf: url), let meta = try? decoder.decode(Meta.self, from: data)
    else { throw NanoStoreError.unreadable(id) }
    return meta
  }

  /// Every segment's file name, oldest first. Nothing but a segment's name counts.
  public func segmentNames(id: String) throws -> [String] {
    let folder = try folderURL(for: id).appendingPathComponent("segments")
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else {
      throw NanoSegmentError.noSegments(id)
    }
    let found = names.filter(NanoSegmentCoding.isSegmentName).sorted()
    guard !found.isEmpty else { throw NanoSegmentError.noSegments(id) }
    return found
  }

  /// The current segment: its header and entries.
  public func current(id: String) throws -> (header: NanoSegmentHeader, entries: [NanoSegmentEntry]) {
    let name = try segmentNames(id: id).last!
    return try read(id: id, name: name)
  }

  public func read(id: String, name: String) throws -> (header: NanoSegmentHeader, entries: [NanoSegmentEntry]) {
    let (parsed, _) = try load(id: id, name: name)
    return (parsed.header, parsed.entries)
  }

  private func load(id: String, name: String) throws -> (NanoSegmentCoding.Parsed, String) {
    let url = try folderURL(for: id).appendingPathComponent("segments").appendingPathComponent(name)
    guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else {
      throw NanoSegmentError.cannotRead(name)
    }
    return (try NanoSegmentCoding.read(text, file: name), text)
  }

  /// Whether the current segment has no entries.
  public func isFresh(id: String) throws -> Bool { try current(id: id).entries.isEmpty }

  // MARK: Appending

  /// Appends one entry to the current segment, giving it the next `seq` and the clock's time. Returns the entry as written.
  @discardableResult
  public func append(id: String, kind: String, fields: [String: Any] = [:]) throws -> NanoSegmentEntry {
    let name = try segmentNames(id: id).last!
    let (parsed, text) = try load(id: id, name: name)
    var last = parsed.entries.last?.seq ?? 0
    if parsed.torn || !text.hasSuffix("\n") {
      // A torn last line is cut off at the last good line, so the next line never joins it; a notice says so.
      var good = String(decoding: Array(text.utf8.prefix(parsed.goodBytes)), as: UTF8.self)
      if !good.hasSuffix("\n") { good += "\n" }
      let url = try folderURL(for: id).appendingPathComponent("segments").appendingPathComponent(name)
      try good.write(to: url, atomically: true, encoding: .utf8)
      if parsed.torn {
        last += 1
        let notice = NanoSegmentEntry(
          kind: "notice", seq: last, at: clock(),
          fieldsJSON: NanoSegmentCoding.scalar([
            "text": "[dropped an incomplete last entry from \(name) --- the session before this one ended mid-write]", "voice": "harness",
          ]))
        try write(line: NanoSegmentCoding.entryLine(notice, in: timeZone), id: id, name: name)
      }
    }
    let entry = NanoSegmentEntry(
      kind: kind, seq: last + 1, at: clock(), fieldsJSON: NanoSegmentCoding.scalar(fields))
    try write(line: NanoSegmentCoding.entryLine(entry, in: timeZone), id: id, name: name)
    return entry
  }

  /// A `user` entry: the text as typed, and the app's own lines for the turn when there are any.
  @discardableResult
  public func appendUser(id: String, text: String, context: String? = nil) throws -> NanoSegmentEntry {
    var fields: [String: Any] = ["text": text]
    if let context, !context.isEmpty { fields["context"] = context }
    return try append(id: id, kind: "user", fields: fields)
  }

  /// An `assistant` entry with the answer's text and usage; `cut_off` marks an answer cut short.
  @discardableResult
  public func appendAssistant(id: String, answer: NanoAnswer) throws -> NanoSegmentEntry {
    var fields: [String: Any] = ["text": answer.text]
    if answer.cutOff { fields["cut_off"] = true }
    if let reason = answer.stopReason { fields["stop_reason"] = reason.rawValue }
    if let usage = answer.usage, !usage.isEmpty { fields["usage"] = Self.usageFigures(usage) }
    return try append(id: id, kind: "assistant", fields: fields)
  }

  /// A `notice` entry: a status line the app showed. Not in context.
  @discardableResult
  public func appendNotice(id: String, text: String) throws -> NanoSegmentEntry {
    try append(id: id, kind: "notice", fields: ["text": text, "voice": "harness"])
  }

  // MARK: Compaction

  /// Closes the current segment and opens the next: the header (`previous` naming the closed one), the `compaction` entry, then copies of the entries behind the last `keepRecent` messages of the closed segment's context. A copy keeps its `at` and its fields, gets a new `seq` and `kept: true`. Retracted entries and `retract` entries are not copied.
  @discardableResult
  public func compact(
    id: String, summary: String, keepRecent: Int, preTokens: Int? = nil, postTokens: Int? = nil
  ) throws -> String {
    let names = try segmentNames(id: id)
    let (_, entries) = try read(id: id, name: names.last!)
    let live = Self.withoutRetracted(entries)
    let kept = Self.keptTail(of: live, recent: max(0, keepRecent))
    let opened = clock()
    var name = NanoSegmentCoding.fileName(for: opened)
    var when = opened
    while names.contains(name) || name <= names.last! {
      when = when.addingTimeInterval(1)
      name = NanoSegmentCoding.fileName(for: when)
    }
    var fields: [String: Any] = ["summary": summary, "core": "phone", "kept": kept.count]
    if let preTokens { fields["pre_tokens"] = preTokens }
    if let postTokens { fields["post_tokens"] = postTokens }
    var lines = [
      NanoSegmentCoding.headerLine(
        NanoSegmentHeader(version: 1, opened: when, previous: names.last), in: timeZone)
    ]
    var seq = 1
    lines.append(
      NanoSegmentCoding.entryLine(
        NanoSegmentEntry(
          kind: "compaction", seq: seq, at: when, fieldsJSON: NanoSegmentCoding.scalar(fields)),
        in: timeZone))
    for entry in kept {
      seq += 1
      var copy = entry
      copy.seq = seq
      copy.kept = true
      lines.append(NanoSegmentCoding.entryLine(copy, in: timeZone))
    }
    let folder = try folderURL(for: id).appendingPathComponent("segments")
    let url = folder.appendingPathComponent(name)
    try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    return name
  }

  /// The entries without those a `retract` names, and without the `retract` entries.
  static func withoutRetracted(_ entries: [NanoSegmentEntry]) -> [NanoSegmentEntry] {
    let withdrawn = Set(entries.filter { $0.kind == "retract" }.compactMap { $0.int("of") })
    return entries.filter { $0.kind != "retract" && !withdrawn.contains($0.seq) }
  }

  /// The entries from the one that begins the last `recent` messages of the context, to the end: the in-context entries of the tail and the entries between them. A leading `tool_result` or `tool_call` never starts the tail on its own: it backs up to its `assistant` entry.
  static func keptTail(of entries: [NanoSegmentEntry], recent: Int) -> [NanoSegmentEntry] {
    guard recent > 0 else { return [] }
    // Messages: a user, a shared shell, an assistant with its calls, or a tool result; the compaction opens one too.
    var starts: [Int] = []
    for (index, entry) in entries.enumerated() {
      switch entry.kind {
      case "user", "assistant", "tool_result", "compaction": starts.append(index)
      case "shell" where entry.bool("shared") == true: starts.append(index)
      default: break
      }
    }
    guard starts.count > recent else {
      // Everything is recent; the summary has nothing before it.
      return entries.filter { $0.kind != "compaction" }
    }
    var first = starts[starts.count - recent]
    // Back up so a tool result is never kept without the assistant that called it.
    // An approval can sit between a call and its result, so back up to the assistant entry.
    if entries[first].kind == "tool_result" || entries[first].kind == "tool_call" {
      while first > 0, entries[first].kind != "assistant" { first -= 1 }
    }
    return entries[first...].filter { $0.kind != "compaction" }
  }

  // MARK: The context rule

  /// What the model sees, from the current segment: the words of each message, oldest first. A `compaction` entry is the summary message, in `segment-format.md`'s text; a `user` entry keeps its `context`; tool entries are skipped (this store carries words only).
  public func messages(id: String) throws -> [NanoMessage] {
    let (_, entries) = try current(id: id)
    return Self.messages(from: entries)
  }

  public static let compactionPreamble =
    "[context compaction: the turns before these recent ones were summarized to fit the context window. summary of the earlier conversation --- not a user message:]"

  static func messages(from entries: [NanoSegmentEntry]) -> [NanoMessage] {
    var result: [NanoMessage] = []
    for entry in withoutRetracted(entries) where entry.isInContext {
      switch entry.kind {
      case "compaction":
        result.append(
          NanoMessage(
            role: .user, text: compactionPreamble + "\n\n" + (entry.string("summary") ?? ""),
            created: entry.at))
      case "user":
        result.append(
          NanoMessage(
            role: .user, text: entry.string("text") ?? "", created: entry.at,
            context: entry.string("context")))
      case "assistant":
        result.append(
          NanoMessage(
            role: .assistant, text: entry.string("text") ?? "", created: entry.at,
            cutOff: entry.bool("cut_off") ?? false,
            stopReason: (entry.string("stop_reason")).flatMap(NanoStopReason.init(rawValue:)),
            usage: usage(from: entry)))
      default: break
      }
    }
    return result
  }

  static func usageFigures(_ usage: NanoUsage) -> [String: Any] {
    var figures: [String: Any] = [:]
    if let input = usage.inputTokens { figures["input"] = input }
    if let output = usage.outputTokens { figures["output"] = output }
    if let read = usage.cacheReadTokens { figures["cache_read"] = read }
    if let created = usage.cacheWriteTokens { figures["cache_created"] = created }
    return figures
  }

  private static func usage(from entry: NanoSegmentEntry) -> NanoUsage? {
    guard let figures = entry.fields["usage"] as? [String: Any] else { return nil }
    let usage = NanoUsage(
      inputTokens: figures["input"] as? Int, outputTokens: figures["output"] as? Int,
      cacheReadTokens: figures["cache_read"] as? Int, cacheWriteTokens: figures["cache_created"] as? Int)
    return usage.isEmpty ? nil : usage
  }

  /// The conversation as a provider client takes it: the meta and the context's messages.
  public func conversation(id: String) throws -> NanoConversation {
    let meta = try meta(id: id)
    return NanoConversation(
      id: id, providerID: meta.providerID, model: meta.model, created: meta.created,
      system: meta.system, messages: try messages(id: id))
  }

  // MARK: Migration

  /// Writes a segment record for a conversation of the old store: its messages as words-only entries, one `session` first. Does nothing and returns false when the record already exists.
  @discardableResult
  public func migrate(_ conversation: NanoConversation, appVersion: String = "unknown") throws -> Bool {
    let folder = try folderURL(for: conversation.id)
    guard !FileManager.default.fileExists(atPath: folder.appendingPathComponent("meta.json").path)
    else { return false }
    // Built whole, then written: the segment first (atomically), `meta.json` last, so a crash leaves a folder that has no `meta.json` and a later run migrates again.
    let segments = folder.appendingPathComponent("segments")
    try FileManager.default.createDirectory(at: segments, withIntermediateDirectories: true)
    let name = NanoSegmentCoding.fileName(for: conversation.created)
    var lines = [
      NanoSegmentCoding.headerLine(
        NanoSegmentHeader(version: 1, opened: conversation.created), in: timeZone)
    ]
    var seq = 1
    let session: [String: Any] = [
      "mica": appVersion, "core": "phone",
      "provider": "\(conversation.providerID)/\(conversation.model)",
    ]
    lines.append(
      NanoSegmentCoding.entryLine(
        NanoSegmentEntry(
          kind: "session", seq: seq, at: conversation.created,
          fieldsJSON: NanoSegmentCoding.scalar(session)), in: timeZone))
    for message in conversation.messages {
      seq += 1
      var fields: [String: Any] = ["text": message.text]
      let kind: String
      switch message.role {
      case .user:
        kind = "user"
        if let context = message.context, !context.isEmpty { fields["context"] = context }
      case .assistant:
        kind = "assistant"
        if message.cutOff { fields["cut_off"] = true }
        if let reason = message.stopReason { fields["stop_reason"] = reason.rawValue }
        if let usage = message.usage, !usage.isEmpty { fields["usage"] = Self.usageFigures(usage) }
      }
      lines.append(
        NanoSegmentCoding.entryLine(
          NanoSegmentEntry(
            kind: kind, seq: seq, at: message.created, fieldsJSON: NanoSegmentCoding.scalar(fields)),
          in: timeZone))
    }
    try (lines.joined(separator: "\n") + "\n").write(
      to: segments.appendingPathComponent(name), atomically: true, encoding: .utf8)
    try writeMeta(conversation, in: folder)
    return true
  }

  // MARK: Files

  func folderURL(for id: String) throws -> URL {
    guard NanoStore.isValidID(id) else { throw NanoStoreError.invalidID(id) }
    return directory.appendingPathComponent(id, isDirectory: true)
  }

  private func writeMeta(_ conversation: NanoConversation, in folder: URL) throws {
    let meta = Meta(
      core: "phone", providerID: conversation.providerID, model: conversation.model,
      created: conversation.created, system: conversation.system)
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .secondsSince1970
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(meta).write(to: folder.appendingPathComponent("meta.json"), options: .atomic)
  }

  private func openSegment(id: String, previous: String?, opened: Date) throws -> String {
    let folder = try folderURL(for: id).appendingPathComponent("segments")
    let name = NanoSegmentCoding.fileName(for: opened)
    let line = NanoSegmentCoding.headerLine(
      NanoSegmentHeader(version: 1, opened: opened, previous: previous), in: timeZone)
    try (line + "\n").write(
      to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
    return name
  }

  private func write(line: String, id: String, name: String) throws {
    let url = try folderURL(for: id).appendingPathComponent("segments").appendingPathComponent(name)
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    try handle.seekToEnd()
    try handle.write(contentsOf: Data((line + "\n").utf8))
  }
}
