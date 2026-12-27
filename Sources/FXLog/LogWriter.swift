import Foundation

/// A failed log write: the call that failed and its `errno`; for the caller to drop, never the program's error.
public struct LogWriteError: Error, Equatable, CustomStringConvertible {
  public let call: String
  public let code: Int32
  public var description: String { "\(call) failed: \(String(cString: strerror(code)))" }
}

/// The shared writer: many processes, one folder, one `current.log`.
///
/// - Each writer opens the file `current.log` points to, with `O_APPEND`, and writes each line in one `write`.
/// - Before each line it checks that `current.log` still points to its open file (device and inode), and follows a change.
/// - A new file starts when the next midnight in the open file's own offset has passed, or the file has reached 10 MiB.
/// - Rotating is under an `flock` on `.rotate.lock`: the writer reads `current.log` again,
///   and makes a new file only if the open one is still the newest and still due.
/// - The writer that makes a new file deletes the folder's log files older than 30 days,
///   except those the parent folder's `KEEP-SINCE` holds (a file whose next midnight is after that time).
/// - Not thread-safe: call it from one serial queue.
public final class LogWriter {
  /// A file that has reached this many bytes is followed by a new one.
  public static let maxFileBytes = 10 * 1024 * 1024
  /// The link to the newest file.
  public static let current = "current.log"
  /// The file rotating writers take an `flock` on.
  public static let lock = ".rotate.lock"

  private struct Open {
    let fd: Int32
    let stamp: LogFileStamp?
    let dev: dev_t
    let ino: ino_t
  }

  public let directory: URL
  private let maxBytes: Int
  private var open: Open?

  /// A writer for a program's folder, e.g. `~/.local/state/fx-agents/logs/fx-macroscope/`.
  ///
  /// - Nothing is made until the first `writeLine`.
  /// - `maxBytes` is a smaller size limit, for tests.
  public init(directory: URL, maxBytes: Int = LogWriter.maxFileBytes) {
    self.directory = directory
    self.maxBytes = maxBytes
  }

  deinit { closeOpen() }

  /// Writes one line (a line break is added), starting a new file first when one is due.
  ///
  /// An error is for the caller to drop.
  public func writeLine(_ line: String, at now: LogTime) throws {
    followCurrent()
    if isDue(now) { try rotate(now) }
    guard let open else { throw LogWriteError(call: "open", code: ENOENT) }
    var bytes = Array(line.utf8)
    bytes.append(0x0A)
    try Self.writeAll(open.fd, bytes)
  }

  // MARK: - following current.log

  private var currentPath: String { directory.appendingPathComponent(Self.current).path }

  /// Keeps the open file if `current.log` still points to it, else opens what it points to, else nothing.
  private func followCurrent() {
    var st = stat()
    guard stat(currentPath, &st) == 0 else {
      closeOpen()
      return
    }
    if let open, open.dev == st.st_dev, open.ino == st.st_ino { return }
    closeOpen()
    open = openCurrent()
  }

  private func openCurrent() -> Open? {
    guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: currentPath) else { return nil }
    let name = (target as NSString).lastPathComponent
    let fd = Darwin.open(directory.appendingPathComponent(name).path, O_WRONLY | O_APPEND | O_CLOEXEC)
    guard fd >= 0 else { return nil }
    guard let opened = Self.opened(fd, name: name) else {
      Darwin.close(fd)
      return nil
    }
    return opened
  }

  private static func opened(_ fd: Int32, name: String) -> Open? {
    var st = stat()
    guard fstat(fd, &st) == 0 else { return nil }
    return Open(fd: fd, stamp: LogFileStamp(fileName: name), dev: st.st_dev, ino: st.st_ino)
  }

  private func closeOpen() {
    if let open { Darwin.close(open.fd) }
    open = nil
  }

  // MARK: - rotating

  /// No file is open, or the open one has passed its midnight or its size.
  private func isDue(_ now: LogTime) -> Bool {
    guard let open else { return true }
    var st = stat()
    let size = fstat(open.fd, &st) == 0 ? Int(st.st_size) : 0
    return LogFileStamp.mustRotate(open.stamp, size: size, now: now.epoch, maxBytes: maxBytes)
  }

  private func rotate(_ now: LogTime) throws {
    try makeDirectory()
    let lockFD = try Self.takeLock(directory.appendingPathComponent(Self.lock).path)
    defer { Darwin.close(lockFD) }
    // another writer may have rotated while this one waited for the lock
    followCurrent()
    guard isDue(now) else { return }
    let name = LogFileStamp.fileName(for: now)
    let path = directory.appendingPathComponent(name).path
    var fd = Darwin.open(path, O_WRONLY | O_APPEND | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
    if fd < 0, errno == EEXIST {
      // a file of that second exists already: write to it
      fd = Darwin.open(path, O_WRONLY | O_APPEND | O_CLOEXEC)
    }
    guard fd >= 0 else { throw LogWriteError(call: "open \(name)", code: errno) }
    let tmp = directory.appendingPathComponent(".current.\(getpid()).tmp").path
    unlink(tmp)
    guard symlink(name, tmp) == 0 else {
      let code = errno
      Darwin.close(fd)
      throw LogWriteError(call: "symlink", code: code)
    }
    guard rename(tmp, currentPath) == 0 else {
      let code = errno
      Darwin.close(fd)
      unlink(tmp)
      throw LogWriteError(call: "rename", code: code)
    }
    guard let opened = Self.opened(fd, name: name) else {
      Darwin.close(fd)
      throw LogWriteError(call: "fstat", code: errno)
    }
    closeOpen()
    open = opened
    sweep(now: now.epoch)
  }

  /// The file in the folder's parent that holds a time to keep logs from (item 003946).
  public static let keepSinceFile = "KEEP-SINCE"

  /// Deletes the log files older than 30 days, except those `KEEP-SINCE` holds; a failure leaves them for the next rotation.
  ///
  /// `KEEP-SINCE` is read at each sweep, never cached; absent or unparseable is the plain rule.
  private func sweep(now: Int) {
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
    let keepPath = directory.deletingLastPathComponent().appendingPathComponent(Self.keepSinceFile).path
    let keepSince = LogFileStamp.keepSince(text: try? String(contentsOfFile: keepPath, encoding: .utf8))
    for old in LogFileStamp.expired(names, at: now, keepSince: keepSince) {
      unlink(directory.appendingPathComponent(old).path)
    }
  }

  /// The folder, made 0700 (with any parents) on first write.
  private func makeDirectory() throws {
    do {
      try FileManager.default.createDirectory(
        at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    } catch {
      throw LogWriteError(call: "mkdir", code: (error as NSError).code == NSFileWriteNoPermissionError ? EACCES : EIO)
    }
  }

  /// An exclusive `flock`, held until the descriptor is closed.
  private static func takeLock(_ path: String) throws -> Int32 {
    let fd = Darwin.open(path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)
    guard fd >= 0 else { throw LogWriteError(call: "open lock", code: errno) }
    while flock(fd, LOCK_EX) != 0 {
      if errno == EINTR { continue }
      let code = errno
      Darwin.close(fd)
      throw LogWriteError(call: "flock", code: code)
    }
    return fd
  }

  private static func writeAll(_ fd: Int32, _ bytes: [UInt8]) throws {
    var done = 0
    while done < bytes.count {
      let n = bytes[done...].withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
      if n < 0 {
        if errno == EINTR { continue }
        throw LogWriteError(call: "write", code: errno)
      }
      done += n
    }
  }
}
