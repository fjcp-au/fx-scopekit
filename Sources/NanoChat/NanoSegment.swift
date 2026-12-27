import Foundation


/// A problem with a segment file, named as mitp's `segment-format.md` names its refusals.
public enum NanoSegmentError: Error, Equatable, Sendable {
  /// The conversation has no `segments/` directory, or it holds no segment.
  case noSegments(String)
  /// A segment file that cannot be read.
  case cannotRead(String)
  /// The first line is not a header this build reads.
  case badHeader(String)
  /// A header `version` newer than this build reads.
  case newerVersion(file: String, version: Int)
  /// A line that is not an entry, other than a torn last line.
  case badEntry(file: String, line: Int)
}


/// The header line of a segment: `{"format":"mica-conversation-segment","version":1,"opened":…,"previous":…}`.
public struct NanoSegmentHeader: Equatable, Sendable {
  public static let format = "mica-conversation-segment"
  /// The highest header version this build reads. Version 2 carries `emergency_compaction` and `emergency_clear`, which are in context and which the phone never writes, so it is refused rather than read wrongly.
  public static let maxVersion = 1

  public var version: Int
  public var opened: Date
  /// The file name of the segment this one follows; nil for the first.
  public var previous: String?

  public init(version: Int = 1, opened: Date, previous: String? = nil) {
    self.version = version
    self.opened = opened
    self.previous = previous
  }
}


/// One entry of a segment: a JSON object of one line.
///
/// `fields` holds everything but `kind`, `seq`, `at` and `kept`. A reader keeps the fields it does not know, so a copy into a new segment carries them unchanged.
public struct NanoSegmentEntry: Equatable, Sendable {
  public var kind: String
  public var seq: Int
  public var at: Date
  public var kept: Bool
  /// The kind's own fields, as JSON text of one object (`{}` for none): kept as text so the type stays `Sendable` and `Equatable`.
  public var fieldsJSON: String

  public init(kind: String, seq: Int, at: Date, kept: Bool = false, fieldsJSON: String = "{}") {
    self.kind = kind
    self.seq = seq
    self.at = at
    self.kept = kept
    self.fieldsJSON = fieldsJSON
  }

  /// A string field, or nil.
  public func string(_ key: String) -> String? { fields[key] as? String }

  /// An integer field, or nil.
  public func int(_ key: String) -> Int? { fields[key] as? Int }

  /// A bool field, or nil.
  public func bool(_ key: String) -> Bool? { fields[key] as? Bool }

  var fields: [String: Any] {
    guard let data = fieldsJSON.data(using: .utf8),
      let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    else { return [:] }
    return object
  }

  /// Whether the entry is in the model's context (before any `retract`): `user`, `assistant`, `tool_call`, `tool_result`, `compaction`, and a `shell` that is shared. (`emergency_compaction` and `emergency_clear` are in context too, but only a version 2 segment holds them, and this build refuses that.)
  var isInContext: Bool {
    switch kind {
    case "user", "assistant", "tool_call", "tool_result", "compaction": return true
    case "shell": return bool("shared") == true
    default: return false
    }
  }
}


/// Reads and writes the lines of segments. Pure: no file access.
enum NanoSegmentCoding {
  static let nameFormat = "yyyy-MM-dd'T'HHmmss'Z'"

  /// `2026-10-30T041200Z.jsonl`, in UTC.
  static func fileName(for date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.dateFormat = nameFormat
    return formatter.string(from: date) + ".jsonl"
  }

  /// Whether a file name is a segment's.
  static func isSegmentName(_ name: String) -> Bool {
    guard name.hasSuffix(".jsonl") else { return false }
    let stem = String(name.dropLast(".jsonl".count))
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.dateFormat = nameFormat
    return formatter.date(from: stem) != nil
  }

  /// An RFC 3339 stamp in the given zone, to the second.
  static func stamp(_ date: Date, in timeZone: TimeZone) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.timeZone = timeZone
    formatter.formatOptions = [.withInternetDateTime, .withColonSeparatorInTimeZone]
    let text = formatter.string(from: date)
    // The offset is always written: `+00:00`, never `Z`.
    return text.hasSuffix("Z") ? String(text.dropLast()) + "+00:00" : text
  }

  static func parseStamp(_ text: String) -> Date? {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withColonSeparatorInTimeZone]
    return formatter.date(from: text)
  }

  static func headerLine(_ header: NanoSegmentHeader, in timeZone: TimeZone) -> String {
    var object: [String: Any] = [
      "format": NanoSegmentHeader.format, "version": header.version,
      "opened": stamp(header.opened, in: timeZone),
    ]
    object["previous"] = header.previous ?? NSNull()
    return json(object, sortedKeys: false, order: ["format", "version", "opened", "previous"])
  }

  static func entryLine(_ entry: NanoSegmentEntry, in timeZone: TimeZone) -> String {
    var object = entry.fields
    object["kind"] = entry.kind
    object["seq"] = entry.seq
    object["at"] = stamp(entry.at, in: timeZone)
    // `kept: true` marks a copy; a `kept` number (a compaction's count) stays among the fields.
    if entry.kept { object["kept"] = true }
    return json(object, sortedKeys: true, order: ["kind", "seq", "at"])
  }

  /// One line of JSON, slashes unescaped. The keys in `order` come first, in that order, then the rest sorted.
  static func json(_ object: [String: Any], sortedKeys: Bool, order: [String]) -> String {
    var parts: [String] = []
    for key in order where object[key] != nil { parts.append(pair(key, object[key]!)) }
    for key in object.keys.sorted() where !order.contains(key) { parts.append(pair(key, object[key]!)) }
    return "{" + parts.joined(separator: ",") + "}"
  }

  private static func pair(_ key: String, _ value: Any) -> String {
    scalar(key) + ":" + scalar(value)
  }

  static func scalar(_ value: Any) -> String {
    if value is NSNull { return "null" }
    if let object = value as? [String: Any] {
      return "{" + object.keys.sorted().map { pair($0, object[$0]!) }.joined(separator: ",") + "}"
    }
    if let array = value as? [Any] { return "[" + array.map(scalar).joined(separator: ",") + "]" }
    if let text = value as? String {
      guard
        let data = try? JSONSerialization.data(
          withJSONObject: [text], options: [.withoutEscapingSlashes]),
        let wrapped = String(data: data, encoding: .utf8)
      else { return "\"\"" }
      return String(wrapped.dropFirst().dropLast())
    }
    if let number = value as? NSNumber {
      if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
      // NaN and infinity are not JSON.
      if !number.doubleValue.isFinite { return "null" }
      return number.stringValue
    }
    return "null"
  }

  /// Parses the header line, or throws a refusal naming `file`.
  static func parseHeader(_ line: String, file: String) throws -> NanoSegmentHeader {
    guard let data = line.data(using: .utf8),
      let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      object["format"] as? String == NanoSegmentHeader.format,
      let version = object["version"] as? Int, version >= 1,
      let opened = (object["opened"] as? String).flatMap(parseStamp)
    else { throw NanoSegmentError.badHeader(file) }
    guard version <= NanoSegmentHeader.maxVersion else {
      throw NanoSegmentError.newerVersion(file: file, version: version)
    }
    return NanoSegmentHeader(version: version, opened: opened, previous: object["previous"] as? String)
  }

  /// Parses an entry line, or nil when it is not an entry.
  static func parseEntry(_ line: String) -> NanoSegmentEntry? {
    guard let data = line.data(using: .utf8),
      var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      let kind = object["kind"] as? String, let seq = object["seq"] as? Int,
      let at = (object["at"] as? String).flatMap(parseStamp)
    else { return nil }
    // Only a JSON bool is the copy flag; a number is a compaction's count and stays a field.
    var kept = false
    if let flag = object["kept"] as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() {
      kept = flag.boolValue
      object["kept"] = nil
    }
    for key in ["kind", "seq", "at"] { object[key] = nil }
    return NanoSegmentEntry(
      kind: kind, seq: seq, at: at, kept: kept, fieldsJSON: scalar(object))
  }

  /// What a segment's text holds.
  struct Parsed {
    var header: NanoSegmentHeader
    var entries: [NanoSegmentEntry]
    /// True when the last line was torn (no newline, or not an entry) and was dropped.
    var torn: Bool
    /// The length in bytes of the header and the good lines, each with its newline: where a repair truncates.
    var goodBytes: Int
  }

  /// Reads a segment's text: the header, then every entry. A last line that does not parse, or that has no newline after it, is a torn write and is dropped; any other line that does not parse is refused.
  static func read(_ text: String, file: String) throws -> Parsed {
    var lines = text.components(separatedBy: "\n")
    let endsClean = lines.last == ""
    if endsClean { lines.removeLast() }
    guard let first = lines.first else { throw NanoSegmentError.badHeader(file) }
    let header = try parseHeader(first, file: file)
    var parsed = Parsed(
      header: header, entries: [], torn: false, goodBytes: first.utf8.count + 1)
    for (index, line) in lines.dropFirst().enumerated() {
      if line.isEmpty {
        parsed.goodBytes += 1
      } else if !endsClean && index == lines.count - 2 {
        // The last line has no newline: torn, even if it parses (MICA drops it too).
        parsed.torn = true
        break
      } else if let entry = parseEntry(line) {
        parsed.entries.append(entry)
        parsed.goodBytes += line.utf8.count + 1
      } else if index == lines.count - 2 {
        parsed.torn = true
        break
      } else {
        throw NanoSegmentError.badEntry(file: file, line: index + 2)
      }
    }
    return parsed
  }
}
