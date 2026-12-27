import Foundation

// Browsing (fx-macroharness 1.94.0; mitp `docs/browse.md`, mitp 1.102.0): `list-dir` and
// `conversation-history`, and what their answers carry.

/// What a directory entry is (`dir-listing`'s `kind`).
public enum HarnessDirKind: Equatable, Hashable, Sendable {
  case folder
  /// A folder that is a microspace.
  case microspace
  case file
  /// A kind this build doesn't know: draw it as a file.
  case other(String)

  public init(wire: String) {
    switch wire {
    case "folder": self = .folder
    case "microspace": self = .microspace
    case "file": self = .file
    default: self = .other(wire)
    }
  }

  /// True for what opens as a folder.
  public var isFolder: Bool { self == .folder || self == .microspace }
}

/// One entry of a `dir-listing`.
public struct HarnessDirEntry: Equatable, Hashable, Sendable {
  public var name: String
  public var kind: HarnessDirKind
  /// Bytes; 0 for a folder.
  public var size: Int
  /// An offset-aware date-time; may be empty.
  public var modified: String

  public init(name: String, kind: HarnessDirKind, size: Int = 0, modified: String = "") {
    self.name = name
    self.kind = kind
    self.size = size
    self.modified = modified
  }
}

/// Why a browse request was refused (`browse-refused`'s `reason`).
public enum BrowseRefusal: Equatable, Hashable, Sendable {
  /// The microspace is outside the macrospace this window serves.
  case outside
  case notFound
  case notAFolder
  /// A path that climbs out of the microspace, or isn't a path.
  case badPath
  /// A `before` that isn't a cursor for the conversation.
  case badCursor
  case failed
  /// A reason this build doesn't know.
  case other(String)

  public init(wire: String) {
    switch wire {
    case "outside": self = .outside
    case "not-found": self = .notFound
    case "not-a-folder": self = .notAFolder
    case "bad-path": self = .badPath
    case "bad-cursor": self = .badCursor
    case "failed": self = .failed
    default: self = .other(wire)
    }
  }
}

/// The outcome of a typed browse call.
public enum BrowseResult<Value: Sendable>: Sendable {
  case success(Value)
  case refused(BrowseRefusal, message: String)
  /// The transport failed, or the harness answered something else.
  case failed(String)
}

/// One page of history, as `HarnessClient.conversationHistory` returns it.
public struct HarnessHistoryPage: Equatable, Sendable {
  public var conversation: String
  /// Oldest first, each as compact JSON text; prepend to what is held.
  public var entries: [String]
  /// The cursor for the next older page; nil when `more` is false.
  public var before: String?
  public var more: Bool

  public init(conversation: String, entries: [String], before: String?, more: Bool) {
    self.conversation = conversation
    self.entries = entries
    self.before = before
    self.more = more
  }
}

extension HarnessClient {
  /// Lists `path` (nil: the root) of the microspace at `microspace`; `dotFiles` includes
  /// the hidden ones.
  public func listDir(
    microspace: String, path: String? = nil, dotFiles: Bool = false
  ) async -> BrowseResult<[HarnessDirEntry]> {
    switch await request(.listDir(microspace: microspace, path: path, dotFiles: dotFiles)) {
    case .dirListing(_, _, _, let entries): return .success(entries)
    case .browseRefused(_, let reason, let message): return .refused(reason, message: message)
    case .error(_, _, let message, _): return .failed(message)
    default: return .failed("unexpected answer to list-dir")
    }
  }

  /// One page of `conversation`'s history; `before` is the previous page's cursor (nil:
  /// the newest page), `limit` 0 the harness's default.
  public func conversationHistory(
    conversation: String, microspace: String? = nil, before: String? = nil, limit: Int = 0
  ) async -> BrowseResult<HarnessHistoryPage> {
    let asked = HarnessRequest.conversationHistory(
      conversation: conversation, microspace: microspace, before: before, limit: limit)
    switch await request(asked) {
    case .historyPage(_, let conversation, let entries, let before, let more):
      return .success(
        HarnessHistoryPage(
          conversation: conversation, entries: entries, before: before, more: more))
    case .browseRefused(_, let reason, let message): return .refused(reason, message: message)
    case .error(_, _, let message, _): return .failed(message)
    default: return .failed("unexpected answer to conversation-history")
    }
  }
}
