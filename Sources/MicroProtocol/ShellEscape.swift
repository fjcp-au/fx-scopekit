#if os(macOS) || os(Linux)
  import Foundation
  #if canImport(Darwin)
    import Darwin
  #elseif canImport(Glibc)
    import Glibc
  #endif

  /// One `$`/`$$` line run for MICA's `shell` gate: the client's side of what MICA's
  /// core-side escape did (fx-microharness `shell_escape::stream`), so MICA never runs the
  /// human's line itself. The process leads its own process group, so an interrupt
  /// reaches everything it started; stdout and stderr share one pipe, in order; stdin
  /// is `/dev/null` (an interactive program reads EOF instead of hanging), or, for a
  /// line run over ssh, a pipe held open until the run ends or is interrupted, whose
  /// close tells the far end to stop. Events arrive on background threads, `finished`
  /// always last; the caller hops to wherever it lives.
  public final class ShellEscape: @unchecked Sendable {
    public enum Event: Equatable, Sendable {
      /// The next piece of output, never splitting a UTF-8 character.
      case output(String)
      /// The run is over: all its output, and the exit code as a shell reports it
      /// (128 plus the signal for a signal death; 130 whenever it was interrupted).
      /// `report` is what the run printed between the last pair of `reportMarker`s, cut
      /// out of the output; nil without a marker, or when the run printed none.
      case finished(output: String, code: Int, report: String? = nil)
    }

    /// What the process reads.
    public enum Input: Sendable {
      /// `/dev/null`.
      case none
      /// A pipe nothing is written to, closed when the run ends or is interrupted.
      case held
    }

    /// How long an interrupted run has to die of SIGINT before its group gets SIGKILL.
    public static let interruptGrace: TimeInterval = 2
    /// How long an interrupted run's background stragglers may hold the output open
    /// once the process itself has gone.
    static let stragglerWait: TimeInterval = 0.2

    public let executable: String
    public let arguments: [String]
    private let environment: [String: String]
    private let currentDirectory: URL?
    private let input: Input
    private let deliver: @Sendable (Event) -> Void
    private var filter: ReportFilter?

    private let lock = NSLock()
    private var pid: pid_t = 0
    private var heldInput: Int32 = -1
    private var output = ""
    private var exitCode: Int?
    private var readerDone = false
    private var interrupted = false
    private var finished = false

    public init(
      executable: String, arguments: [String], environment: [String: String],
      currentDirectory: URL?, input: Input = .none, reportMarker: String? = nil,
      deliver: @escaping @Sendable (Event) -> Void
    ) {
      self.executable = executable
      self.arguments = arguments
      self.environment = environment
      self.currentDirectory = currentDirectory
      self.input = input
      self.filter = reportMarker.map(ReportFilter.init(marker:))
      self.deliver = deliver
    }

    /// Starts the run. Throws when the process can't be started at all (no such
    /// executable, a missing directory); nothing is delivered then.
    public func start() throws {
      let out = try Self.pipe()
      var held: (read: Int32, write: Int32)?
      if input == .held {
        do { held = try Self.pipe() } catch {
          close(out.read)
          close(out.write)
          throw error
        }
      }
      let pid: pid_t
      do {
        pid = try spawn(output: out.write, input: held?.read)
      } catch {
        for fd in [out.read, out.write, held?.read, held?.write].compactMap(\.self) { close(fd) }
        throw error
      }
      close(out.write)
      if let held { close(held.read) }
      lock.withLock {
        self.pid = pid
        self.heldInput = held?.write ?? -1
      }
      read(out.read)
      wait(for: pid)
    }

    /// Stops the run as ⌃C would: SIGINT to its process group (and the held input
    /// closed), SIGKILL after `interruptGrace`. It finishes with code 130. A no-op once
    /// finished or already interrupted.
    public func interrupt() {
      let pid: pid_t? = lock.withLock {
        guard !finished, !interrupted, self.pid > 0 else { return nil }
        interrupted = true
        closeHeldInput()
        if exitCode != nil { scheduleStragglerFinish() }
        return self.pid
      }
      guard let pid else { return }
      kill(-pid, SIGINT)
      DispatchQueue.global().asyncAfter(deadline: .now() + Self.interruptGrace) {
        kill(-pid, SIGKILL)
      }
    }

    // MARK: Spawning

    private static func pipe() throws -> (read: Int32, write: Int32) {
      var fds: [Int32] = [0, 0]
      guard Glue.pipe(&fds) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
      for fd in fds { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
      return (fds[0], fds[1])
    }

    /// posix_spawn, for what Foundation's `Process` can't do: a process group of its
    /// own, and signal dispositions reset (the app ignores SIGPIPE; an ignored signal
    /// would stay ignored across exec, and `yes | head` would never end).
    private func spawn(output: Int32, input: Int32?) throws -> pid_t {
      #if canImport(Darwin)
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
      #else
        var actions = posix_spawn_file_actions_t()
        var attributes = posix_spawnattr_t()
      #endif
      posix_spawn_file_actions_init(&actions)
      posix_spawnattr_init(&attributes)
      defer {
        posix_spawn_file_actions_destroy(&actions)
        posix_spawnattr_destroy(&attributes)
      }
      if let input {
        posix_spawn_file_actions_adddup2(&actions, input, 0)
      } else {
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
      }
      posix_spawn_file_actions_adddup2(&actions, output, 1)
      posix_spawn_file_actions_adddup2(&actions, output, 2)
      if let currentDirectory {
        posix_spawn_file_actions_addchdir_np(&actions, currentDirectory.path)
      }
      var flags = Int32(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK)
      #if canImport(Darwin)
        // Only stdin, stdout and stderr cross: MICA's own pipes must not, or a closed
        // stdin would never reach it while a `$` line runs.
        flags |= Int32(POSIX_SPAWN_CLOEXEC_DEFAULT)
      #endif
      posix_spawnattr_setflags(&attributes, Int16(flags))
      posix_spawnattr_setpgroup(&attributes, 0)
      var defaults = sigset_t()
      sigemptyset(&defaults)
      for signal in [SIGPIPE, SIGINT, SIGQUIT, SIGTERM, SIGHUP] { sigaddset(&defaults, signal) }
      posix_spawnattr_setsigdefault(&attributes, &defaults)
      var mask = sigset_t()
      sigemptyset(&mask)
      posix_spawnattr_setsigmask(&attributes, &mask)

      let argv = ([executable] + arguments).map { strdup($0) } + [nil]
      let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
      defer { for pointer in argv + envp { free(pointer) } }
      var pid: pid_t = 0
      let status = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
      guard status == 0 else { throw POSIXError(.init(rawValue: status) ?? .EIO) }
      return pid
    }

    // MARK: Reading and waiting

    private func read(_ fd: Int32) {
      Thread.detachNewThread { [self] in
        var buffer = [UInt8](repeating: 0, count: 8192)
        var pending: [UInt8] = []
        while true {
          let count = Glue.read(fd, &buffer, buffer.count)
          if count > 0 {
            pending += buffer[..<count]
            let whole = Self.wholeCharacters(pending)
            if whole > 0 {
              emit(String(decoding: pending[..<whole], as: UTF8.self))
              pending.removeFirst(whole)
            }
          } else if count < 0, errno == EINTR {
            continue
          } else {
            break
          }
        }
        if !pending.isEmpty { emit(String(decoding: pending, as: UTF8.self)) }
        close(fd)
        lock.withLock {
          readerDone = true
          finishIfDone()
        }
      }
    }

    private func wait(for pid: pid_t) {
      Thread.detachNewThread { [self] in
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1, errno == EINTR {}
        lock.withLock {
          exitCode = Self.shellStyle(status)
          if interrupted { scheduleStragglerFinish() }
          finishIfDone()
        }
      }
    }

    /// Delivers a chunk; dropped once the run has finished (an interrupted run's
    /// stragglers).
    private func emit(_ text: String) {
      lock.withLock {
        guard !finished else { return }
        let shown = filter?.feed(text) ?? text
        guard !shown.isEmpty else { return }
        output += shown
        deliver(.output(shown))
      }
    }

    /// Call with the lock held.
    private func finishIfDone() {
      guard !finished, readerDone, exitCode != nil else { return }
      finish()
    }

    /// An interrupted run's background stragglers may hold the output open: once the
    /// process itself is gone, stop waiting for them. Call with the lock held.
    private func scheduleStragglerFinish() {
      DispatchQueue.global().asyncAfter(deadline: .now() + Self.stragglerWait) { [self] in
        lock.withLock {
          if !finished, exitCode != nil { finish() }
        }
      }
    }

    /// Call with the lock held.
    private func finish() {
      finished = true
      closeHeldInput()
      // Held back in case it began a report, but none followed: it was output after all.
      if let rest = filter?.flush(), !rest.isEmpty {
        output += rest
        deliver(.output(rest))
      }
      deliver(
        .finished(output: output, code: interrupted ? 130 : exitCode ?? 1, report: filter?.report))
    }

    /// Call with the lock held.
    private func closeHeldInput() {
      guard heldInput >= 0 else { return }
      close(heldInput)
      heldInput = -1
    }

    /// A wait status as a shell reports it: the exit code, or 128 plus the signal.
    static func shellStyle(_ status: Int32) -> Int {
      let signal = status & 0x7f
      return signal == 0 ? Int((status >> 8) & 0xff) : 128 + Int(signal)
    }

    /// How many leading bytes form whole UTF-8 characters: a character split across
    /// reads waits for its tail.
    static func wholeCharacters(_ bytes: [UInt8]) -> Int {
      var start = bytes.count - 1
      while start >= 0, bytes.count - start < 4, bytes[start] & 0xC0 == 0x80 { start -= 1 }
      guard start >= 0, (0xC0..<0xF8).contains(bytes[start]) else { return bytes.count }
      let needed = bytes[start] >= 0xF0 ? 4 : bytes[start] >= 0xE0 ? 3 : 2
      return bytes.count - start < needed ? start : bytes.count
    }
  }

  /// Cuts a run's reports out of its streamed output: what it prints between two copies
  /// of `marker` (fresh per run, so the line's own output can't know it), wherever the
  /// reads split them. Text that might begin a marker is held back until it's clear; the
  /// last whole report wins. Pure, so it's tested without a process.
  struct ReportFilter {
    let marker: String
    /// Not yet delivered: a possible start of a marker, or an unclosed report.
    private var held = ""
    private(set) var report: String?

    init(marker: String) { self.marker = marker }

    /// The part of `text` (with anything held from before) that is output.
    mutating func feed(_ text: String) -> String {
      held += text
      var shown = ""
      while true {
        guard let open = held.range(of: marker, options: .literal) else {
          let keep = partialMarkerLength(at: held)
          shown += held.dropLast(keep)
          held = String(held.suffix(keep))
          return shown
        }
        let rest = held[open.upperBound...]
        guard let close = rest.range(of: marker, options: .literal) else {
          shown += held[..<open.lowerBound]
          held = String(held[open.lowerBound...])
          return shown
        }
        shown += held[..<open.lowerBound]
        report = String(rest[..<close.lowerBound])
        held = String(rest[close.upperBound...])
      }
    }

    /// What's still held when the run ends: never a report, so it is output.
    mutating func flush() -> String {
      defer { held = "" }
      return held
    }

    /// How many trailing characters of `text` could be the start of a marker.
    private func partialMarkerLength(at text: String) -> Int {
      for length in stride(from: min(marker.count - 1, text.count), through: 1, by: -1)
      where text.hasSuffix(marker.prefix(length)) {
        return length
      }
      return 0
    }
  }

  /// The C calls whose names the class's own methods shadow.
  private enum Glue {
    static func pipe(_ fds: inout [Int32]) -> Int32 {
      #if canImport(Darwin)
        Darwin.pipe(&fds)
      #else
        Glibc.pipe(&fds)
      #endif
    }

    static func read(_ fd: Int32, _ buffer: inout [UInt8], _ count: Int) -> Int {
      #if canImport(Darwin)
        Darwin.read(fd, &buffer, count)
      #else
        Glibc.read(fd, &buffer, count)
      #endif
    }
  }
#endif
