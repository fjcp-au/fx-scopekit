import Foundation

/// A worker's or shell's Level 3 state (agent and worker states design, fx-agents-arch
/// `docs/2026-12-01-agent-states-design.md`, "Workers: the Level 3 states"): the token maha
/// sends as `status` on a worker and on a shell, with its name, Level 2 and 1, what the user can
/// do to it, whether it waits on him, and its cog.
///
/// - The output spin is the apps': a `spinning` input leaves Running as it is.
/// - A token this build doesn't know is `.unknown`; an absent one is nil (`from(_:)`).
public enum WorkerStatus: String, Sendable, Hashable, CaseIterable {
  case needsApproval = "needs-approval"
  case stopping
  case starting
  case queued
  case running
  case idle
  /// A command said it waits on purpose (fx-microprotocol 8.15.0's sleep mark): the shell
  /// stays busy.
  case sleeping
  case scheduled
  /// A harness worker's failure, which no agent owns: red.
  case failedHarness = "failed-harness"
  case failed
  case stopped
  case skipped
  case done
  /// A token this build doesn't know.
  case unknown

  /// The status of a wire token; any word this build doesn't know is `.unknown`.
  public init(token: String) {
    self = Self(rawValue: token) ?? .unknown
  }

  /// The wire token.
  public var token: String { rawValue }

  /// The status in a decoded JSON object's `status`: nil when absent or not a string.
  public static func from(_ object: [String: Any]) -> WorkerStatus? {
    (object["status"] as? String).map(WorkerStatus.init(token:))
  }

  // MARK: The table

  /// The Level 3 name. Running keeps its name with `spinning`.
  public func displayName(spinning: Bool = false) -> String {
    switch self {
    case .needsApproval: "Needs approval"
    case .stopping: "Stopping"
    case .starting: "Starting"
    case .queued: "Queued"
    case .running: "Running"
    case .idle: "Idle"
    case .sleeping: "Sleeping"
    case .scheduled: "Scheduled"
    case .failedHarness: "Failed (harness's)"
    case .failed: "Failed"
    case .stopped: "Stopped"
    case .skipped: "Skipped"
    case .done: "Done"
    case .unknown: "Unknown"
    }
  }

  /// The Level 3 name, as a still row says it.
  public var name: String { displayName(spinning: false) }

  /// Level 2.
  public var level2: StateLevel2 {
    switch self {
    case .needsApproval: .waitingOnYou
    case .stopping: .windingDown
    case .starting, .queued: .waking
    case .running: .working
    case .idle, .sleeping: .resting
    case .scheduled, .failedHarness, .failed, .stopped, .skipped, .done: .off
    case .unknown: .unknown
    }
  }

  /// Level 1: Off for the Off group, Unknown for Unknown, On for the rest.
  public var level1: StateLevel1 { level2.level1 }

  /// What the user can do to it (the preview's "You can"); nil for Stopping, which nothing can
  /// change, and for Unknown.
  public var youCan: WorkerAction? {
    switch self {
    case .scheduled, .queued: .cancel
    case .done, .stopped, .skipped, .failed, .failedHarness: .view
    case .starting, .running, .sleeping: .stop
    case .idle: .close
    case .needsApproval: .answer
    case .stopping, .unknown: nil
    }
  }

  /// Whether it waits on the human: what is dark red.
  public var waitingOnYou: Bool {
    switch self {
    case .needsApproval, .failedHarness, .unknown: true
    default: false
    }
  }

  /// The cog. A spinning Running keeps its look: the kicks from the output turn the cog.
  public var look: RowIconLook {
    switch self {
    case .scheduled: Self.cog(.ended, .outline, .disc("clock", .ended))
    case .done: Self.cog(.ended, .outline)
    case .stopped: Self.cog(.ended, .outline, .disc("stop", .ended, scale: 1.3))
    case .skipped: Self.cog(.ended, .outline, .disc("forward.fill", .ended))
    case .failed: Self.cog(.ended, .outline, .disc("exclamationmark", .ended, scale: 1.3))
    case .failedHarness:
      Self.cog(.needsYou, .outline, .disc("exclamationmark", .needsYou, scale: 1.3))
    case .starting: Self.cog(.idle, motion: .pulse)
    case .queued: Self.cog(.idle, .solid, .disc("line.3.horizontal", .idle))
    case .idle: Self.cog(.idle)
    case .sleeping: Self.cog(.idle, .solid, .bare("zzz", .idle))
    case .running: Self.cog(.working, motion: .pulse)
    case .needsApproval:
      Self.cog(.needsYou, .solid, .bare("hand.raised.fill", .needsYou, scale: 1.25))
    case .stopping: Self.cog(.idle, .solid, .disc("stop", .idle, scale: 1.3), motion: .pulse)
    case .unknown: Self.cog(.needsYou, .outline)
    }
  }

  private static func cog(
    _ tone: StatusTone, _ fill: RowIconLook.Fill = .solid, _ badge: RowIconLook.Badge? = nil,
    motion: RowIconLook.Motion = .still
  ) -> RowIconLook {
    RowIconLook(shape: .cog, tone: tone, fill: fill, badge: badge, motion: motion)
  }

  // MARK: The fallback

  /// The status worked out from a worker's `state` word and whether an agent owns it
  /// (`WorkerStatus::from_state`), for a maha that sends no `status`. A failed worker with no
  /// owner is Failed (harness's); the harness's "a later good run clears it" is maha's to know.
  /// A `state` this build doesn't know, or none, is Unknown.
  public init(stateWord state: String?, owned: Bool) {
    switch state {
    case "scheduled": self = .scheduled
    case "queued": self = .queued
    case "running": self = .running
    case "done": self = .done
    case "failed": self = owned ? .failed : .failedHarness
    case "stopped": self = .stopped
    case "skipped": self = .skipped
    default: self = .unknown
    }
  }

  /// A shell's fallback: Running while a command runs or waits (`busy`), else Idle.
  public init(shellBusy busy: Bool) {
    self = busy ? .running : .idle
  }
}
