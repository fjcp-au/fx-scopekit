import Foundation
import MacsSharedCore

// Usage limits in a summary (fx-microprotocol 6.6.0, `docs/limits.md`; arch's
// `docs/2026-11-26-limits-and-cold-resume-design.md`, Parts 5 and 6): the `limited` state and
// the `limit` object (`HarnessSessionSummary.limit`). A row's colour, symbol and words come
// from MacsSharedCore: `SessionStatusKind.limited`, `LimitStatus.symbol` and
// `LimitStatus.words(now:timeZone:)`.

extension HarnessSessionSummary {
  /// Whether the agent is limited: the state says so. An open approval or question decides
  /// first (the harness sends `approval` or `waiting` while one is open), so a limited agent
  /// at the cold gate reads as `approval`.
  public var isLimited: Bool { state == "limited" }

  /// The limit a row says: the summary's `limit`; for a `limited` state with no `limit`
  /// object (a harness that sent the state alone) a limit of an unknown kind, so the row still
  /// says "Limited"; nil when not limited.
  public var limitStatus: LimitStatus? {
    limit ?? (isLimited ? LimitStatus(kind: .other) : nil)
  }

  /// The agent's limit: for a file session, its agent's summary says (the file session's own
  /// has none); for any other kind, its own.
  public var agentLimitStatus: LimitStatus? { agentSummary?.limitStatus ?? limitStatus }
}
