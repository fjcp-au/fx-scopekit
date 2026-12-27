import Foundation


public enum NanoStoreError: Error, Equatable, Sendable {
  /// The id is not a file name the store writes: it holds only letters, digits, `-` and `_`.
  case invalidID(String)
  case notFound(String)
  /// The file exists but is not a conversation.
  case unreadable(String)
}


/// Conversations on disk: one `<id>.json` per conversation in a directory the caller gives.
///
/// A file holds the model, the provider id (never the key), the created time and the messages. A save writes a temp file and renames it into place, so a crash leaves the old file or the new one, never half of one.
public struct NanoStore: Sendable {
  public let directory: URL

  public init(directory: URL) {
    self.directory = directory
  }

  /// Whether an id is safe as a file name.
  public static func isValidID(_ id: String) -> Bool {
    !id.isEmpty && id.count <= 128
      && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
  }

  /// Writes the conversation, replacing its file.
  public func save(_ conversation: NanoConversation) throws {
    let target = try fileURL(for: conversation.id)
    let manager = FileManager.default
    try manager.createDirectory(at: directory, withIntermediateDirectories: true)
    let data = try Self.encoder.encode(conversation)
    let temp = directory.appendingPathComponent(".\(conversation.id).json.tmp-\(UUID().uuidString)")
    do {
      try data.write(to: temp)
      if manager.fileExists(atPath: target.path) {
        _ = try manager.replaceItemAt(target, withItemAt: temp)
      } else {
        try manager.moveItem(at: temp, to: target)
      }
    } catch {
      try? manager.removeItem(at: temp)
      throw error
    }
  }

  /// Reads one conversation.
  public func load(id: String) throws -> NanoConversation {
    let url = try fileURL(for: id)
    guard FileManager.default.fileExists(atPath: url.path) else { throw NanoStoreError.notFound(id) }
    guard let data = try? Data(contentsOf: url),
      let conversation = try? Self.decoder.decode(NanoConversation.self, from: data)
    else { throw NanoStoreError.unreadable(id) }
    return conversation
  }

  /// Every conversation, newest activity first. A file that is not a conversation is skipped, and so is a leftover temp file.
  public func list() throws -> [NanoConversationSummary] {
    let manager = FileManager.default
    guard manager.fileExists(atPath: directory.path) else { return [] }
    let urls = try manager.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
    var summaries: [NanoConversationSummary] = []
    for url in urls where url.pathExtension == "json" {
      let name = url.deletingPathExtension().lastPathComponent
      guard Self.isValidID(name), let conversation = try? load(id: name), conversation.id == name
      else { continue }
      summaries.append(NanoConversationSummary(conversation))
    }
    return summaries.sorted { first, second in
      first.lastActivity != second.lastActivity
        ? first.lastActivity > second.lastActivity : first.id < second.id
    }
  }

  /// Deletes a conversation; deleting one that is not there is not an error.
  public func delete(id: String) throws {
    let url = try fileURL(for: id)
    guard FileManager.default.fileExists(atPath: url.path) else { return }
    try FileManager.default.removeItem(at: url)
  }

  func fileURL(for id: String) throws -> URL {
    guard Self.isValidID(id) else { throw NanoStoreError.invalidID(id) }
    return directory.appendingPathComponent(id + ".json")
  }

  private static var encoder: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .secondsSince1970
    return encoder
  }

  private static var decoder: JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .secondsSince1970
    return decoder
  }
}
