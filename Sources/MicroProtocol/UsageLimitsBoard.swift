#if canImport(Observation)
  import Foundation
  import Observation

  /// The account's usage limits as a front end holds them (code split D, piece 5): the
  /// newest figures of each source, however they arrive: the harness's `usage-limits`
  /// (sent after `hello` and on each newer set) or a session's `usage-limits` event.
  ///
  /// An older set from a slower session never replaces a newer one
  /// (`MicaUsageLimits.keeping`). The board is kept across reconnects: the figures are the
  /// account's, not a connection's.
  @MainActor
  @Observable
  public final class UsageLimitsBoard {
    /// The newest figures, by source.
    public private(set) var limits: [String: MicaUsageLimits] = [:]

    public init() {}

    /// The newest figures of each source, in order of source.
    public var newest: [MicaUsageLimits] { limits.values.sorted { $0.source < $1.source } }

    /// Keeps `figures` for their source when they supersede what is held. Returns whether
    /// the board changed (what a caller persists or redraws on).
    @discardableResult
    public func keep(_ figures: MicaUsageLimits) -> Bool {
      let kept = MicaUsageLimits.keeping(figures, over: limits[figures.source])
      guard limits[figures.source] != kept else { return false }
      limits[figures.source] = kept
      return true
    }

    /// Reads `payload`, the text of a `usage-limits` message (the harness's own, or a
    /// session's `event` payload), and keeps what it holds. Any other text, or figures
    /// without a `source` and an `observed_at`, are ignored. Returns whether the board
    /// changed.
    @discardableResult
    public func receive(payload: String) -> Bool {
      guard payload.contains("usage-limits"), case .usageLimits(let figures)? = MicaMessage(line: payload)
      else { return false }
      return keep(figures)
    }

    /// The newest figures per source across several boards (each harness's), in order of
    /// source.
    public static func newest(across boards: [UsageLimitsBoard]) -> [MicaUsageLimits] {
      MicaUsageLimits.newest(boards.flatMap { $0.limits.values }).sorted { $0.source < $1.source }
    }
  }
#endif
