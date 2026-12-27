#if os(macOS) || os(Linux)
  import Foundation

  /// One MICA process speaking the protocol: launched with pipes for stdin, stdout and
  /// stderr, its stdout framed into lines and decoded, its stderr passed on as
  /// diagnostics. Outputs are delivered in order from a background thread; the caller
  /// hops to wherever it lives. `exited` always comes last, after both streams have
  /// drained, so nothing MICA wrote is lost to the exit race.
  public final class MicaSession: @unchecked Sendable {
    public let executable: URL
    public let arguments: [String]

    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errors = Pipe()
    private let deliver: @Sendable (MicaOutput) -> Void
    /// Writes go through one queue: a pipe write can block when MICA isn't reading, and
    /// never on the caller's (main) thread.
    private let writes = DispatchQueue(label: "MicaSession.writes")
    private let lock = NSLock()
    private var inputOpen = true
    private var started = false

    public init(
      executable: URL, arguments: [String], environment: [String: String],
      currentDirectory: URL?, deliver: @escaping @Sendable (MicaOutput) -> Void
    ) {
      self.executable = executable
      self.arguments = arguments
      self.deliver = deliver
      process.executableURL = executable
      process.arguments = arguments
      process.environment = environment
      process.currentDirectoryURL = currentDirectory
      process.standardInput = input
      process.standardOutput = output
      process.standardError = errors
    }

    /// Starts the process and its readers. Throws when it can't be launched at all (no
    /// such executable, an unusable directory); nothing is delivered then.
    public func start() throws {
      // A write to a MICA that has just died must fail as an error, not kill the app
      // with SIGPIPE.
      signal(SIGPIPE, SIG_IGN)
      let drained = DispatchGroup()
      drained.enter()
      drained.enter()
      drained.enter()
      process.terminationHandler = { _ in drained.leave() }
      try process.run()
      lock.withLock { started = true }
      read(output.fileHandleForReading, done: drained) { line in
        MicaMessage(line: line).map(MicaOutput.message) ?? Self.stray(line)
      }
      read(errors.fileHandleForReading, done: drained) { line in
        .diagnostic(ANSI.stripped(line))
      }
      drained.notify(queue: .global()) { [process, deliver] in
        let signalled = process.terminationReason == .uncaughtSignal
        deliver(.exited(signalled ? nil : process.terminationStatus))
      }
    }

    public var isRunning: Bool { process.isRunning }

    public var processIdentifier: Int32 { process.processIdentifier }

    /// Writes one line to MICA. Ignored once input is closed.
    public func send(_ message: MicaInput) {
      let open = lock.withLock { inputOpen }
      guard open else { return }
      let data = Data((message.wireLine + "\n").utf8)
      writes.async { [input] in
        try? input.fileHandleForWriting.write(contentsOf: data)
      }
    }

    /// Closes MICA's stdin: at its next gate it reads end of input and quits.
    public func closeInput() {
      let wasOpen = lock.withLock {
        defer { inputOpen = false }
        return inputOpen
      }
      guard wasOpen else { return }
      writes.async { [input] in try? input.fileHandleForWriting.close() }
    }

    /// Ends the session: closing stdin is enough for MICA (protocol v1 cuts any turn or
    /// `$` command short, saves the conversation and exits 0, promptly). SIGTERM after
    /// `grace`, then SIGKILL two seconds later, is only the backstop for a process that
    /// isn't listening — a hung ssh, say. Returns at once.
    public func end(grace: Duration = .seconds(5)) {
      guard lock.withLock({ started }) else { return }
      closeInput()
      let pid = process.processIdentifier
      DispatchQueue.global().asyncAfter(deadline: .now() + grace.timeInterval) {
        [process] in
        guard process.isRunning else { return }
        process.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
          if process.isRunning { kill(pid, SIGKILL) }
        }
      }
    }

    /// Reads `handle` to end of stream on its own thread, delivering one output per
    /// complete line (and the unterminated tail, if any).
    private func read(
      _ handle: FileHandle, done: DispatchGroup, decode: @escaping @Sendable (String) -> MicaOutput
    ) {
      let deliver = self.deliver
      Thread.detachNewThread {
        var framer = LineFramer()
        while true {
          let chunk = handle.availableData
          if chunk.isEmpty { break }
          for line in framer.append(chunk) { deliver(decode(line)) }
        }
        if let tail = framer.finish() { deliver(decode(tail)) }
        done.leave()
      }
    }

    private static func stray(_ line: String) -> MicaOutput {
      .stray(ANSI.stripped(line))
    }
  }

  extension Duration {
    fileprivate var timeInterval: TimeInterval {
      let (seconds, attoseconds) = components
      return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
    }
  }
#endif
