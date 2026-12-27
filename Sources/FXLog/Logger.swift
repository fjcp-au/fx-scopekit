import Foundation

#if canImport(os)
  import os
#endif

/// Where a program's lines go: one serial queue writes them, and each also goes to `os.Logger`.
///
/// - Lines below `level` are dropped before their text is built.
/// - A write that fails is dropped, and is never the program's error.
public final class LogSink: @unchecked Sendable {
  public let level: LogLevel
  public let agent: String?
  public let subsystem: String?
  private let pid: Int
  private let now: @Sendable () -> Date
  private let queue = DispatchQueue(label: "fx-log.writer", qos: .utility)
  // confined to `queue`
  private let writer: LogWriter?
  #if canImport(os)
    private let osLock = NSLock()
    private var osLoggers: [String: os.Logger] = [:]
  #endif

  /// - `directory`: the program's folder; nil writes no file (a test, or `os.Logger` alone).
  /// - `subsystem`: the app's `os.Logger` subsystem; nil sends no copy to `os.Logger`.
  /// - `agent`: the agent's mail address, or its name when it has none.
  public init(
    directory: URL?, level: LogLevel = .default, subsystem: String? = nil, agent: String? = nil,
    pid: Int = Int(ProcessInfo.processInfo.processIdentifier),
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.level = level
    self.subsystem = subsystem
    self.agent = agent
    self.pid = pid
    self.now = now
    self.writer = directory.map { LogWriter(directory: $0) }
  }

  /// Writes the line if `level` is on; for `critical`, the line is on disk when this returns.
  public func emit(_ level: LogLevel, category: String, _ text: @autoclosure () -> String) {
    guard level >= self.level else { return }
    let text = text()
    let time = LogTime(date: now())
    copyToOSLog(level, category: category, text)
    guard writer != nil else { return }
    let line = LogLine.format(
      time: time, level: level, pid: pid, agent: agent, target: category, text: text)
    if level == .critical {
      queue.sync { self.append(line, time) }
    } else {
      queue.async { self.append(line, time) }
    }
  }

  /// Waits until every line given so far is written.
  public func flush() { queue.sync {} }

  private func append(_ line: String, _ time: LogTime) {
    try? writer?.writeLine(line, at: time)
  }

  private func copyToOSLog(_ level: LogLevel, category: String, _ text: String) {
    #if canImport(os)
      guard let subsystem else { return }
      osLock.lock()
      let log: os.Logger
      if let cached = osLoggers[category] {
        log = cached
      } else {
        log = os.Logger(subsystem: subsystem, category: category)
        osLoggers[category] = log
      }
      osLock.unlock()
      let type: OSLogType
      switch level {
      case .trace, .debug: type = .debug
      case .info: type = .info
      case .warning: type = .default
      case .error: type = .error
      case .critical: type = .fault
      }
      // contents appear at debug and trace only: keep them out of the unified log's plain view
      if level <= .debug {
        log.log(level: type, "\(text, privacy: .private)")
      } else {
        log.log(level: type, "\(text, privacy: .public)")
      }
    #endif
  }
}

/// `LogCenter.start` couldn't choose a folder.
public enum LogStartError: Error, Equatable {
  /// iOS has no default folder: pass the app's `Documents/logs/<program>/`.
  case folderRequired
}

/// The program's one sink, set once at start.
///
/// - Until `start`, a `Logger` writes nothing.
public enum LogCenter {
  private static let lock = NSLock()
  nonisolated(unsafe) private static var current: LogSink?

  /// The sink every `Logger(category:)` uses.
  public static var sink: LogSink? {
    lock.lock()
    defer { lock.unlock() }
    return current
  }

  /// Starts the program's logging; a second call replaces the first.
  ///
  /// - `program` must be a program name (`InvalidProgramName` otherwise).
  /// - `directory` nil is the Mac's folder (`LogFolder.mac`); on iOS it is required, as `Documents/logs/<program>/`.
  @discardableResult
  public static func start(
    program: String, level: LogLevel = .default, directory: URL? = nil, subsystem: String? = nil,
    agent: String? = nil
  ) throws -> LogSink {
    _ = try LogFolder.checked(program)
    let folder: URL
    if let directory {
      folder = directory
    } else {
      #if os(macOS)
        folder = try LogFolder.mac(program: program)
      #else
        throw LogStartError.folderRequired
      #endif
    }
    let sink = LogSink(directory: folder, level: level, subsystem: subsystem, agent: agent)
    lock.lock()
    current = sink
    lock.unlock()
    return sink
  }

  /// Forgets the sink, for tests.
  static func reset() {
    lock.lock()
    current = nil
    lock.unlock()
  }

  /// Waits until every line given so far is written; call before an exit the program chooses.
  public static func flush() { sink?.flush() }
}

/// A logger for one category (the line's target): `Logger(category: "hub").info("connected")`.
///
/// - Text is built only when the level is on, so a `debug` call with a costly string is cheap when off.
/// - `critical` is for the known fatal paths: the line is written before it returns.
public struct Logger: Sendable {
  public let category: String
  private let fixed: LogSink?

  public init(category: String) {
    self.category = category
    self.fixed = nil
  }

  /// A logger on its own sink, for tests.
  public init(category: String, sink: LogSink) {
    self.category = category
    self.fixed = sink
  }

  private func emit(_ level: LogLevel, _ text: @autoclosure () -> String) {
    (fixed ?? LogCenter.sink)?.emit(level, category: category, text())
  }

  public func trace(_ text: @autoclosure () -> String) { emit(.trace, text()) }
  public func debug(_ text: @autoclosure () -> String) { emit(.debug, text()) }
  public func info(_ text: @autoclosure () -> String) { emit(.info, text()) }
  public func warning(_ text: @autoclosure () -> String) { emit(.warning, text()) }
  public func error(_ text: @autoclosure () -> String) { emit(.error, text()) }
  public func critical(_ text: @autoclosure () -> String) { emit(.critical, text()) }
}
