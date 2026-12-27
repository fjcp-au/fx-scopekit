import MacsSharedCore
import SwiftUI

/// The prompt cache's countdown (`CacheCountdown`): `cache 4:12`, amber under a minute,
/// `cache cold` dimmed once past, and nothing at all when there's no expiry. `prefix` goes
/// before it only when it shows (`" · "` after a context percentage). The font and the plain
/// colour are the surrounding text's.
///
/// It redraws only when its text changes (`CacheCountdownSchedule`): each second in the last
/// ten minutes, each minute before, and not at all once it reads cold. An idle transcript's
/// cold countdown costs nothing, where a timeline ticking each second kept every window
/// updating.
public struct CacheCountdownView: View {
  public var expiresAt: Date?
  public var prefix: String

  public init(expiresAt: Date?, prefix: String = "") {
    self.expiresAt = expiresAt
    self.prefix = prefix
  }

  public var body: some View {
    if let expiresAt {
      TimelineView(CacheCountdownSchedule(expiresAt: expiresAt)) { context in
        if let countdown = CacheCountdown(expiresAt: expiresAt, now: context.date) {
          Text(prefix) + Text(countdown.text).foregroundStyle(countdown.tone.style)
        }
      }
      // A new expiry (a new turn re-arms it) starts a new timeline: one that has ended
      // would otherwise stay ended.
      .id(expiresAt)
    }
  }
}

/// When a countdown to `expiresAt` changes what it shows: now, then each `nextTick` until the
/// expiry, where it ends.
public struct CacheCountdownSchedule: TimelineSchedule, Sendable {
  public var expiresAt: Date

  public init(expiresAt: Date) {
    self.expiresAt = expiresAt
  }

  public struct Entries: Sequence, IteratorProtocol, Sendable {
    var expiresAt: Date
    var pending: Date?

    public mutating func next() -> Date? {
      guard let current = pending else { return nil }
      pending = CacheCountdown.nextTick(expiresAt: expiresAt, after: current)
      return current
    }
  }

  public func entries(from startDate: Date, mode: TimelineScheduleMode) -> Entries {
    Entries(expiresAt: expiresAt, pending: startDate)
  }
}

extension CacheCountdown.Tone {
  /// The tone's style: the surrounding text's for plain, orange when expiring (the
  /// attention tone's amber), tertiary when cold.
  public var style: AnyShapeStyle {
    switch self {
    case .plain: AnyShapeStyle(.foreground)
    case .expiring: AnyShapeStyle(Color.orange)
    case .cold: AnyShapeStyle(.tertiary)
    }
  }
}
