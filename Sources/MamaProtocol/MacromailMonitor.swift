import Foundation
import Observation

/// What a window's Macromail pane shows, built from one mover's outputs: the lifecycle,
/// the latest microbox report, the held messages, and a log of what happened. Pure state:
/// `apply` returns what the app must do about an output (post or withdraw a notification,
/// stop a mover it can't talk to), so the whole of it is testable without a process.
@MainActor
@Observable
public final class MacromailMonitor {
  public enum Phase: Equatable, Sendable {
    /// No mover: the window has no root (an unsaved macrospace).
    case off
    /// Launched; no microbox report yet.
    case starting
    /// Running, nothing held.
    case watching
    /// Running, with at least one message held.
    case holding
    /// Stopped cleanly (exit 0).
    case ended
    /// Stopped otherwise: a non-zero code, or nil for a signal.
    case exited(Int32?)
    /// Couldn't be launched at all.
    case failedToStart(String)
    /// It said hello in a protocol this client doesn't speak; MACS stops it.
    case incompatible(protocolVersion: Int)

    /// A mover process is (or should be) alive.
    public var isRunning: Bool {
      switch self {
      case .starting, .watching, .holding: true
      default: false
      }
    }
  }

  /// What the app must do about an output.
  public enum Effect: Equatable, Sendable {
    /// A message was held for the first time: one notification per id.
    case notify(Hold)
    /// A held message was delivered or withdrawn, or its mover is gone: clear its
    /// notification (its badge count has already dropped).
    case withdraw(id: String)
    /// The mover speaks another protocol: end it.
    case stop
    /// How many messages wait in each microbox's inbox, by path: after every report,
    /// and empty once the mover is gone (nothing is known about any inbox then).
    case inboxes([String: Int])
  }

  public struct Entry: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
      case delivered(Delivery)
      case held(Hold)
      case withdrawn(id: String, path: String)
      case error(String)
      /// MACS's own line: the mover started, stopped, or was asked to restart.
      case note(String)
    }

    public let id: Int
    public let time: Date
    public let kind: Kind

    public init(id: Int, time: Date, kind: Kind) {
      self.id = id
      self.time = time
      self.kind = kind
    }
  }

  /// The log keeps this many entries, dropping the oldest.
  public static let logLimit = 500
  /// Stderr lines kept for an unexpected exit's report.
  public static let diagnosticLimit = 40

  public private(set) var phase: Phase = .off
  /// The mover's version and scan interval, from its `hello`.
  public private(set) var moverVersion: String?
  public private(set) var intervalSeconds: Double?
  /// The latest report, in the mover's order.
  public private(set) var microboxes: [Microbox] = []
  /// Held messages by id, as last reported.
  public private(set) var held: [String: Hold] = [:]
  /// Newest last.
  public private(set) var log: [Entry] = []
  /// When the last message was delivered: the row's last activity and its ring.
  public private(set) var lastDelivery: Date?

  @ObservationIgnored private var running = false
  @ObservationIgnored private var saidBye = false
  /// This launch has sent its first microbox report.
  @ObservationIgnored private var reported = false
  @ObservationIgnored private var diagnostics: [String] = []
  @ObservationIgnored private var nextEntryID = 0

  public init() {}

  public var heldCount: Int { held.count }

  /// A fresh launch: the previous mover's report goes, the log stays (with a note).
  public func started(note: String? = nil, now: Date = .now) {
    phase = .starting
    running = true
    saidBye = false
    reported = false
    moverVersion = nil
    intervalSeconds = nil
    microboxes = []
    diagnostics = []
    if let note { append(.note(note), at: now) }
  }

  /// No root, so no mover: nothing to watch.
  public func turnedOff() {
    phase = .off
    microboxes = []
  }

  /// The launch failed before any output.
  public func failedToStart(_ reason: String, now: Date = .now) -> [Effect] {
    running = false
    phase = .failedToStart(reason)
    append(.error("couldn't start fx-macromail: \(reason)"), at: now)
    return releaseHeld()
  }

  /// MACS is stopping the mover and won't watch for its exit (the window is closing, or
  /// the root moved): it counts as ended now, and what it held is released.
  public func stopped(now: Date = .now) -> [Effect] {
    guard running else { return [] }
    running = false
    phase = .ended
    append(.note("fx-macromail stopped"), at: now)
    return releaseHeld()
  }

  /// A line MACS wants in the log, e.g. that it asked for a restart.
  public func note(_ text: String, now: Date = .now) {
    append(.note(text), at: now)
  }

  public func apply(_ output: MacromailOutput, now: Date = .now) -> [Effect] {
    switch output {
    case .message(let event): return apply(event, now: now)
    case .stray(let text), .diagnostic(let text):
      diagnostics.append(text)
      if diagnostics.count > Self.diagnosticLimit {
        diagnostics.removeFirst(diagnostics.count - Self.diagnosticLimit)
      }
      return []
    case .exited(let code):
      return exited(code, now: now)
    }
  }

  private func apply(_ event: MacromailEvent, now: Date) -> [Effect] {
    switch event {
    case .hello(let version, let protocolVersion, let interval):
      moverVersion = version
      intervalSeconds = interval
      guard protocolVersion == macromailProtocolVersion else {
        phase = .incompatible(protocolVersion: protocolVersion)
        append(
          .error(
            "fx-macromail \(version) speaks protocol \(protocolVersion); this FXMacroscope "
              + "speaks \(macromailProtocolVersion). Update whichever is older."),
          at: now)
        return [.stop]
      }
      return []
    case .microboxes(let boxes):
      microboxes = boxes
      reported = true
      settlePhase()
      return [.inboxes(Dictionary(boxes.map { ($0.path, $0.inbox) }, uniquingKeysWith: max))]
    case .delivered(let delivery):
      lastDelivery = now
      append(.delivered(delivery), at: now)
      return release(delivery.id)
    case .held(let hold):
      let isNew = held[hold.id] == nil
      held[hold.id] = hold
      append(.held(hold), at: now)
      settlePhase()
      return isNew ? [.notify(hold)] : []
    case .withdrawn(let id, let path):
      append(.withdrawn(id: id, path: path), at: now)
      return release(id)
    case .error(let message):
      append(.error(message), at: now)
      return []
    case .bye:
      saidBye = true
      return []
    case .unknown:
      return []
    }
  }

  private func exited(_ code: Int32?, now: Date) -> [Effect] {
    running = false
    if case .incompatible = phase {
      // Stopped on purpose; the error is already in the log.
    } else if code == 0 {
      phase = .ended
      append(.note("fx-macromail stopped"), at: now)
    } else {
      phase = .exited(code)
      let how = code.map { "with code \($0)" } ?? "on a signal"
      let unasked = saidBye ? "" : " without saying bye"
      append(.error("fx-macromail exited \(how)\(unasked)"), at: now)
      if !diagnostics.isEmpty {
        append(.error(diagnostics.joined(separator: "\n")), at: now)
      }
    }
    diagnostics = []
    return releaseHeld()
  }

  private func release(_ id: String) -> [Effect] {
    guard held.removeValue(forKey: id) != nil else { return [] }
    settlePhase()
    return [.withdraw(id: id)]
  }

  /// A mover that's gone holds nothing and knows no inbox: its notifications, badge and
  /// mail alerts go with it (a new mover re-reports anything still stuck or waiting).
  private func releaseHeld() -> [Effect] {
    let ids = held.keys.sorted()
    held = [:]
    return ids.map { .withdraw(id: $0) } + [.inboxes([:])]
  }

  /// Holding while anything is held; otherwise Starting until the first report, then
  /// Watching.
  private func settlePhase() {
    guard running, phase.isRunning else { return }
    phase = !held.isEmpty ? .holding : reported ? .watching : .starting
  }

  private func append(_ kind: Entry.Kind, at time: Date) {
    log.append(Entry(id: nextEntryID, time: time, kind: kind))
    nextEntryID += 1
    if log.count > Self.logLimit { log.removeFirst(log.count - Self.logLimit) }
  }
}
