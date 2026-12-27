import Foundation

// Compacting agents before a quit or restart that loads a new prompt or tools (133819; mitp's
// `docs/prepare-cold.md`, "On a client's link"). The client asks with
// `HarnessClient.prepareCold()`, hears `HarnessMessage.prepareColdProgress` while any agent is
// still going, and gets one `HarnessMessage.prepareColdAnswer`.

/// The counts in the harness's answer to `prepare-cold`.
public struct PrepareColdAnswer: Equatable, Sendable {
  /// Agents that compacted.
  public var compacted: Int
  /// Agents that did not, by the MICA's reason (`same-prefix`, `cold`, `small`, `limited`).
  public var skipped: [String: Int]
  /// Agents whose compaction failed; 0 when absent.
  public var failed: Int
  /// Agents still compacting when the harness stopped waiting; 0 when absent.
  public var going: Int
  /// Agents whose MICA doesn't offer `prepare-cold`; 0 when absent.
  public var notAsked: Int

  public init(
    compacted: Int = 0, skipped: [String: Int] = [:], failed: Int = 0, going: Int = 0,
    notAsked: Int = 0
  ) {
    self.compacted = compacted
    self.skipped = skipped
    self.failed = failed
    self.going = going
    self.notAsked = notAsked
  }

  /// Decodes one. Every count is optional (the harness leaves out a 0), and a count that isn't
  /// a whole number reads as 0, as does a reason's.
  init(object: [String: Any]) {
    let fields = HarnessMessage.Fields(object)
    var skipped: [String: Int] = [:]
    if let reasons = object["skipped"] as? [String: Any] {
      let inner = HarnessMessage.Fields(reasons)
      for key in reasons.keys { skipped[key] = inner.int(key) ?? 0 }
    }
    self.init(
      compacted: fields.int("compacted") ?? 0, skipped: skipped, failed: fields.int("failed") ?? 0,
      going: fields.int("going") ?? 0, notAsked: fields.int("not_asked") ?? 0)
  }

  /// Every agent that was skipped, whatever the reason.
  public var skippedTotal: Int { skipped.values.reduce(0, +) }

  /// Whether any agent was still compacting when the harness stopped waiting.
  public var anyGoing: Bool { going > 0 }
}

extension HarnessMessage {
  /// "Compacting 3 of 8 agents", for the sheet while a quit waits; empty when `total` is 0.
  public static func prepareColdWords(done: Int, total: Int) -> String {
    guard total > 0 else { return "" }
    return "Compacting \(min(max(done, 0), total)) of \(total) \(total == 1 ? "agent" : "agents")"
  }
}
