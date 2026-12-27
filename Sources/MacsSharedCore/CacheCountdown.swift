import Foundation

/// The countdown to when a session's prompt cache expires, shown after its context
/// percentage (`42% · cache 4:12`) so the user knows whether replying now is cheap
/// (fx-agents-arch backlog `20261113125347-cache-countdown`). Pure: the text and a tone
/// for one moment; `CacheCountdownView` (MacsShared) redraws it only when its text changes
/// (`nextTick`), on the Mac and the phone alike.
public struct CacheCountdown: Equatable, Sendable {
  /// How the countdown is drawn.
  public enum Tone: Equatable, Sendable {
    /// More than a minute left: drawn as the text around it.
    case plain
    /// Under a minute left: amber.
    case expiring
    /// Past: dimmed.
    case cold
  }

  public var text: String
  public var tone: Tone

  public init(text: String, tone: Tone) {
    self.text = text
    self.tone = tone
  }

  /// The countdown at `now` to `expiresAt`; nil (nothing shown) when there's no expiry.
  /// - ten minutes or less: minutes and seconds, `cache 4:12` (the seconds rounded up, so
  ///   it reads `cache 0:01` until the very end), amber under a minute
  /// - above ten minutes: whole minutes, `cache 52m`
  /// - an hour or more: hours and minutes, `cache 1h 0m`
  /// - past: `cache cold`, dimmed
  /// The text is lowercase throughout (the user, 1 Dec 2026: `cache 4:12`).
  public init?(expiresAt: Date?, now: Date) {
    guard let expiresAt else { return nil }
    let left = expiresAt.timeIntervalSince(now)
    guard left > 0 else {
      self.init(text: "cache cold", tone: .cold)
      return
    }
    let seconds = Int(left.rounded(.up))
    let minutes = Int(left) / 60
    if seconds <= 600 {
      let clock = "\(seconds / 60):" + String(format: "%02d", seconds % 60)
      self.init(text: "cache \(clock)", tone: seconds < 60 ? .expiring : .plain)
    } else if minutes < 60 {
      self.init(text: "cache \(minutes)m", tone: .plain)
    } else {
      self.init(text: "cache \(minutes / 60)h \(minutes % 60)m", tone: .plain)
    }
  }

  /// How far past a change a tick falls, so the clock's rounding can never draw the old text.
  public static let tickLead: TimeInterval = 0.05

  /// The next moment after `date` the countdown's text changes, for a view to redraw at; nil
  /// once it is cold, which never changes again.
  /// - ten minutes or less left: each second (the text is the seconds rounded up)
  /// - more: each minute (the text is whole minutes), and the moment ten minutes are left
  /// - then expiry itself
  /// Each falls `tickLead` after the change, and the dates are strictly increasing, so a walk
  /// of `nextTick` from any start ends at the expiry. The text shows up to `tickLead` late.
  public static func nextTick(expiresAt: Date, after date: Date) -> Date? {
    // Half the lead is added so that a tick, asked from its own date, moves on.
    let ahead = expiresAt.timeIntervalSince(date) + tickLead / 2
    guard ahead > 0 else { return nil }
    // The largest whole second, or minute above ten, that is left strictly less than `ahead`.
    let left = ahead > 600 ? 60 * (ahead / 60).rounded(.up) - 60 : ahead.rounded(.up) - 1
    return expiresAt.addingTimeInterval(tickLead - left)
  }
}
