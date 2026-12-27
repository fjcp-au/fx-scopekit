#if canImport(Observation)
  import Foundation
  import MacsSharedCore
  import Observation

  /// The account's extra usage as a front end holds it: the newest figures of each source,
  /// however they arrive: the harness's `usage-spend` (sent after `hello` and on each newer
  /// set) or a session's `usage-spend` event. The twin of `UsageLimitsBoard`.
  ///
  /// An older set from a slower session never replaces a newer one (`UsageSpend.keeping`; a tie
  /// goes to the later arrival). The board is kept across reconnects: the figures are the
  /// account's, not a connection's.
  @MainActor
  @Observable
  public final class UsageSpendBoard {
    /// The newest figures, by source.
    public private(set) var spends: [String: UsageSpend] = [:]

    public init() {}

    /// The newest figures of each source, in order of source.
    public var newest: [UsageSpend] { spends.values.sorted { $0.source < $1.source } }

    /// Keeps `figures` for their source when they supersede what is held. Returns whether the
    /// board changed.
    @discardableResult
    public func keep(_ figures: UsageSpend) -> Bool {
      let kept = UsageSpend.keeping(figures, over: spends[figures.source])
      guard spends[figures.source] != kept else { return false }
      spends[figures.source] = kept
      return true
    }

    /// Reads `payload`, the text of a `usage-spend` message (the harness's own, or a session's
    /// `event` payload), and keeps what it holds. Any other text, or figures without a `source`
    /// and a `fetched_at`, are ignored. Returns whether the board changed.
    @discardableResult
    public func receive(payload: String) -> Bool {
      guard payload.contains("usage-spend"), case .usageSpend(let figures)? = MicaMessage(line: payload)
      else { return false }
      return keep(figures)
    }

    /// The newest figures per source across several boards (each harness's), in order of source.
    public static func newest(across boards: [UsageSpendBoard]) -> [UsageSpend] {
      var held: [String: UsageSpend] = [:]
      for spend in boards.flatMap({ $0.spends.values }) {
        held[spend.source] = UsageSpend.keeping(spend, over: held[spend.source])
      }
      return held.values.sorted { $0.source < $1.source }
    }
  }
#endif
