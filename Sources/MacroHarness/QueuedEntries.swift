import Foundation

/// Which of an agent session's queued entries a new line can be added to, for the composer
/// that offers "add to the queued message" beside "queue as a new one" (6.22.0).
///
/// Pure: the queue is an input (`HarnessSessionSummary.queued`).
///
/// ```swift
/// let target = QueuedEntries.lastAppendable(summary)   // nil: queue a new entry
/// await client.queue(session: id, text: text, append: target != nil)
/// ```
public enum QueuedEntries {
  /// The entry the harness adds an appended line to: the last of the queue that a watcher
  /// queued (not mail's), when it isn't a shell line (a `$` line, which carries its shell).
  /// Nil when there is none, or when that last watcher entry is a shell line, and
  /// `queue(append: true)` then makes a new entry. It never looks back past a shell line:
  /// the text would land ahead of it and reorder what was typed (6.22.1).
  ///
  /// This is the client's guess (the harness judges by the entry's own shell field): trust
  /// the `queued` reply's id, which says which entry the text went to.
  public static func lastAppendable(_ queued: [HarnessQueuedLine]) -> HarnessQueuedLine? {
    guard let last = queued.last(where: \.isWithdrawable), !isShellLine(last.text) else {
      return nil
    }
    return last
  }

  /// The same, for a session's summary.
  public static func lastAppendable(_ summary: HarnessSessionSummary) -> HarnessQueuedLine? {
    lastAppendable(summary.queued)
  }

  /// A shell line: `$ ls`, a `$` and a space (or nothing else) before the command.
  static func isShellLine(_ text: String) -> Bool {
    text == "$" || text.hasPrefix("$ ")
  }
}
