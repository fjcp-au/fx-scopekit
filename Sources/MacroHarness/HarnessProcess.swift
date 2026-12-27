import Foundation

#if os(macOS) || os(Linux)
  /// One harness process, spoken to over its stdin and stdout: the local transport, and
  /// the lifecycle link (closing its stdin stops the harness, its sessions with it). Its
  /// stdout lines go through `client`; everything else arrives as an `Event`, in order,
  /// from a background thread. `exited` always comes last, after both streams have
  /// drained and every waiting request has had its `error`.
  public final class HarnessProcess: @unchecked Sendable {
    public enum Event: Equatable, Sendable {
      /// A line from the harness that wasn't a reply to a request with a handler.
      case message(HarnessMessage)
      /// A line of the harness's stderr: free text for humans (a usage error, a note,
      /// the login shell's complaints).
      case stderr(String)
      /// The process ended (nil code: killed by a signal).
      case exited(Int32?)
    }

    public let client: HarnessClient

    private let process = Process()
    private let input: Pipe
    private let output = Pipe()
    private let errors = Pipe()
    private let deliver: @Sendable (Event) -> Void
    /// Writes go through one queue: a pipe write can block when the harness isn't
    /// reading, and never on the caller's thread.
    private let writes: DispatchQueue
    private let lock: NSLock
    /// Whether the harness's stdin is still open, read under `lock` by every write.
    private let inputOpen: OpenFlag
    private var started = false

    private final class OpenFlag: @unchecked Sendable { var value = true }

    public init(
      executable: URL, arguments: [String], environment: [String: String]? = nil,
      currentDirectory: URL? = nil, deliver: @escaping @Sendable (Event) -> Void
    ) {
      self.deliver = deliver
      let input = Pipe()
      let lock = NSLock()
      let writes = DispatchQueue(label: "HarnessProcess.writes")
      let open = OpenFlag()
      self.input = input
      self.lock = lock
      self.writes = writes
      inputOpen = open
      // The client writes through here; the flag is read under the lock, so a write
      // after `close` is dropped rather than raced.
      client = HarnessClient(
        write: { line in
          guard lock.withLock({ open.value }) else { return }
          let data = Data((line + "\n").utf8)
          writes.async { try? input.fileHandleForWriting.write(contentsOf: data) }
        },
        deliver: { deliver(.message($0)) })
      process.executableURL = executable
      process.arguments = arguments
      if let environment { process.environment = environment }
      process.currentDirectoryURL = currentDirectory
      process.standardInput = input
      process.standardOutput = output
      process.standardError = errors
    }

    /// Starts the process and its readers. Throws when it can't be launched at all (no
    /// such executable, an unusable directory); nothing is delivered then.
    public func start() throws {
      // A write to a harness that has just died must fail as an error, not kill the
      // app with SIGPIPE.
      signal(SIGPIPE, SIG_IGN)
      let drained = DispatchGroup()
      drained.enter()
      drained.enter()
      drained.enter()
      process.terminationHandler = { _ in drained.leave() }
      try process.run()
      lock.withLock { started = true }
      let client = self.client
      read(output.fileHandleForReading, done: drained) { client.receive(line: $0) }
      let deliver = self.deliver
      read(errors.fileHandleForReading, done: drained) { deliver(.stderr($0)) }
      drained.notify(queue: .global()) { [process, deliver, client] in
        client.transportClosed()
        let signalled = process.terminationReason == .uncaughtSignal
        deliver(.exited(signalled ? nil : process.terminationStatus))
      }
    }

    public var isRunning: Bool { process.isRunning }

    public var processIdentifier: Int32 { process.processIdentifier }

    /// Closes the harness's stdin: it ends every session and exits at once.
    public func close() {
      let wasOpen = lock.withLock {
        defer { inputOpen.value = false }
        return inputOpen.value
      }
      guard wasOpen, lock.withLock({ started }) else { return }
      writes.async { [input] in try? input.fileHandleForWriting.close() }
    }

    /// Reads `handle` to end of stream on its own thread, handing on each complete line
    /// (and the unterminated tail, if any).
    private func read(
      _ handle: FileHandle, done: DispatchGroup, line: @escaping @Sendable (String) -> Void
    ) {
      Thread.detachNewThread {
        Self.pump(handle, line: line)
        done.leave()
      }
    }

    /// Reads `handle` to end of stream on the calling thread. Each pass has its own
    /// autorelease pool: a detached thread's pool is never drained while it runs, so the
    /// chunks `availableData` returns would pile up for the life of the pipe (115727).
    /// `pooled` is false only in the test that shows the growth the pool prevents.
    static func pump(
      _ handle: FileHandle, pooled: Bool = true, line: @Sendable (String) -> Void
    ) {
      var framer = HarnessLineFramer()
      while pass(pooled: pooled, {
        let chunk = handle.availableData
        if chunk.isEmpty { return false }
        for text in framer.append(chunk) { line(text) }
        return true
      }) {}
      if let tail = framer.finish() { line(tail) }
    }

    private static func pass(pooled: Bool, _ body: () -> Bool) -> Bool {
      #if canImport(ObjectiveC)
        if pooled { return autoreleasepool(invoking: body) }
      #endif
      return body()
    }
  }
#endif

/// Splits a byte stream into `\n`-terminated lines (a trailing `\r` dropped), decoding
/// each as UTF-8 only once it is whole, so a character split across reads survives.
public struct HarnessLineFramer: Sendable {
  /// The bytes of the line in progress. A line's start is always offset 0.
  private var buffer: [UInt8] = []
  /// How much of `buffer` is known to hold no newline: the next scan starts here.
  private var scanned = 0
  /// Bytes looked at for a newline over the framer's life: the tests' measure (115120).
  private(set) var bytesScanned = 0

  public init() {}

  /// The lines `chunk` completes. Only the new bytes are scanned, and the lines used are
  /// dropped once per call.
  public mutating func append(_ chunk: Data) -> [String] {
    buffer.append(contentsOf: chunk)
    var lines: [String] = []
    var start = 0
    var cursor = scanned
    while let newline = buffer[cursor...].firstIndex(of: UInt8(ascii: "\n")) {
      bytesScanned += newline - cursor + 1
      var end = newline
      if end > start, buffer[end - 1] == UInt8(ascii: "\r") { end -= 1 }
      lines.append(String(decoding: buffer[start..<end], as: UTF8.self))
      start = newline + 1
      cursor = start
    }
    bytesScanned += buffer.count - cursor
    buffer.removeSubrange(0..<start)
    if buffer.isEmpty, buffer.capacity > 1 << 20 { buffer = [] }
    scanned = buffer.count
    return lines
  }

  /// What's left at the end of the stream: an unterminated last line, or nil.
  public mutating func finish() -> String? {
    defer {
      buffer = []
      scanned = 0
    }
    return buffer.isEmpty ? nil : String(decoding: buffer, as: UTF8.self)
  }
}
