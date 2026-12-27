import Foundation
import Observation

/// One action that waits, and what it acts on (103011, 103856). Each app names its own actions.
public struct BusyKey: Hashable, Sendable {
  public let action: String
  public let target: String
  public init(action: String, target: String) {
    self.action = action
    self.target = target
  }
}

/// How a key's wait ended; the log line carries it.
public enum BusyOutcome: String, Equatable, Sendable {
  /// The result showed.
  case done
  /// The harness refused it.
  case refused
  /// The harness went away mid-wait.
  case lost
  /// No result came by the cap.
  case capped
}

/// What a key's end tells the app's log: the key, the time held and the outcome.
public struct BusyEnded: Equatable, Sendable {
  public let key: BusyKey
  public let held: TimeInterval
  public let outcome: BusyOutcome

  public init(key: BusyKey, held: TimeInterval, outcome: BusyOutcome) {
    self.key = key
    self.held = held
    self.outcome = outcome
  }

  /// The log line: action and target apart, the target quoted since a path may hold spaces.
  public var line: String {
    "busy end action=\(key.action) target=\"\(key.target)\" "
      + "held=\(Int((held * 1000).rounded()))ms outcome=\(outcome.rawValue)"
  }
}

/// The actions that wait for an answer (103011; 103856 lifts it here for macs and isos).
///
/// - **At the click:** `begin` takes the target's key; it refuses while any action on that target
///   is out, so a second click, or a different action on the same row, does nothing.
/// - **After 100 ms:** the mark shows (`isShown`), so a fast call never flickers.
/// - **On every path:** `end` frees the key; a key nobody ends is freed after 10 s.
/// - **Each app** draws the mark and sends `ended` to its own log.
@MainActor @Observable
public final class BusyActions {
  public nonisolated static let showAfter = Duration.milliseconds(100)
  public nonisolated static let giveUpAfter = Duration.seconds(10)

  /// Waits for a duration: a seam, so a test needs no real time.
  @ObservationIgnored public var sleep: @Sendable (Duration) async -> Void = {
    try? await Task.sleep(for: $0)
  }
  /// The time, for how long a key was held: a seam too.
  @ObservationIgnored public var now: @Sendable () -> Date = { Date() }
  /// Hears each key's end and how it ended, for the log.
  @ObservationIgnored public var ended: ((BusyEnded) -> Void)?

  private var begun: [BusyKey: Task<Void, Never>] = [:]
  private var began: [BusyKey: Date] = [:]
  private var shown: Set<BusyKey> = []

  public init() {}

  /// Takes the target's key: false, and nothing to do, when an action on it is already out.
  public func begin(_ key: BusyKey) -> Bool {
    guard !isBusy(key.target) else { return false }
    began[key] = now()
    begun[key] = Task { [weak self] in
      guard let self else { return }
      await self.sleep(Self.showAfter)
      guard self.holds(key) else { return }
      self.shown.insert(key)
      await self.sleep(Self.giveUpAfter - Self.showAfter)
      guard self.holds(key) else { return }
      self.finish(key, .capped)
    }
    return true
  }

  public func end(_ key: BusyKey, outcome: BusyOutcome = .done) { finish(key, outcome) }

  /// Ends every key, when the harness goes away.
  public func endAll(outcome: BusyOutcome = .lost) {
    for key in begun.keys.sorted(by: { ($0.action, $0.target) < ($1.action, $1.target) }) {
      finish(key, outcome)
    }
  }

  /// An action on the target is out: its menu items are off, and a click does nothing.
  public func isBusy(_ target: String) -> Bool { begun.keys.contains { $0.target == target } }

  /// The target's mark shows: its action has waited past the threshold.
  public func isShown(_ target: String) -> Bool { shown.contains { $0.target == target } }

  private func holds(_ key: BusyKey) -> Bool { begun[key] != nil && !Task.isCancelled }

  private func finish(_ key: BusyKey, _ outcome: BusyOutcome) {
    guard let task = begun.removeValue(forKey: key) else { return }
    task.cancel()
    shown.remove(key)
    let start = began.removeValue(forKey: key) ?? now()
    ended?(BusyEnded(key: key, held: max(0, now().timeIntervalSince(start)), outcome: outcome))
  }
}
