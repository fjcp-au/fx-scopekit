#if canImport(Observation)
  import Foundation
  import Observation

  /// Which mail a `mail-waiting` is about (fx-macroharness 0.8.0, "Mail prompting"): a
  /// microspace's (by location), for one conversation (a stamp) or, nil, for a new one.
  public struct HarnessMailKey: Hashable, Sendable {
    public let microspace: String
    public let conversation: String?

    public init(microspace: String, conversation: String?) {
      self.microspace = microspace
      self.conversation = conversation
    }
  }

  /// How much mail waits there, and why the harness can't post it.
  public struct HarnessMailWaiting: Equatable, Sendable {
    public let count: Int
    public let reason: HarnessMailReason

    public init(count: Int, reason: HarnessMailReason) {
      self.count = count
      self.reason = reason
    }
  }

  /// The mail the harness reports it can't post, as a front end holds it (code split D,
  /// piece 5): `mail-waiting` sets an entry, `mail-cleared` removes it.
  ///
  /// A new client is sent every standing `mail-waiting` after its `hello`, so the board is
  /// emptied (`reset()`) when a client is new and left alone when its stream resumed.
  @MainActor
  @Observable
  public final class HarnessMailBoard {
    /// Every entry standing, by what it is for.
    public private(set) var waiting: [HarnessMailKey: HarnessMailWaiting] = [:]

    public init() {}

    /// How many entries wait: what a badge counts.
    public var entries: Int { waiting.count }

    /// How many messages wait, over every entry.
    public var messages: Int { waiting.values.reduce(0) { $0 + $1.count } }

    /// Takes a `mail-waiting` or a `mail-cleared`; any other message is not its business.
    /// Returns whether the board changed.
    @discardableResult
    public func receive(_ message: HarnessMessage) -> Bool {
      switch message {
      case .mailWaiting(let microspace, let conversation, let count, let reason):
        let key = HarnessMailKey(microspace: microspace, conversation: conversation)
        let value = HarnessMailWaiting(count: count, reason: reason)
        guard waiting[key] != value else { return false }
        waiting[key] = value
        return true
      case .mailCleared(let microspace, let conversation):
        return waiting.removeValue(
          forKey: HarnessMailKey(microspace: microspace, conversation: conversation)) != nil
      default:
        return false
      }
    }

    /// Forgets everything: a new client, which the harness sends its standing mail again.
    public func reset() {
      if !waiting.isEmpty { waiting = [:] }
    }
  }
#endif
