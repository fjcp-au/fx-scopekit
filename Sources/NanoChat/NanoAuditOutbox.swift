import Foundation


// The phone's queue of nanoagent audit entries (design `docs/audit-trail-nanoagents-design.md`
// in fx-agents-arch, "The wire" and "Each repo's change"): what a nanoagent did is recorded
// here at once, numbered and stamped by the phone, and sent to every paired Mac's harness as
// each is reached. It needs no harness to run, so a phone in the car keeps its entries until a
// Mac is next connected.


/// One `audit-nano` frame's worth: the install's `client_id` and up to `frameMax` entries, in
/// `client_seq` order.
public struct NanoAuditFrame: Equatable, Sendable {
  public var clientID: String
  public var entries: [NanoAuditEntry]

  public init(clientID: String, entries: [NanoAuditEntry]) {
    self.clientID = clientID
    self.entries = entries
  }
}


/// The queue of entries a phone owes its paired Macs, in one file.
///
/// - **Numbering:** each entry takes the next `client_seq`, from 1, and the phone's time
///   (`client_at`, with its offset). `clientID` (a UUID, made once) and the counter sit in the
///   queue's own file, so they share the file's fate in a backup.
/// - **Limits:** at most `maxEntries` entries and `maxAge`; beyond either the oldest go. The
///   phone sends no count of what it lost: each Mac's harness sees the gap in `client_seq`
///   and records it (`dropped`). The phone never sends a `dropped` entry itself.
/// - **Per pairing:** a Mac is a pairing, whose windows share one log, so the queue keeps one
///   cursor for each: the highest `nano_seq` any of its windows reported. A pairing has a
///   cursor only once a chain of its harness has carried `nano_seq` (`acknowledge`), so a Mac
///   on a harness that predates the wire never holds the queue. An entry leaves the queue
///   once every pairing with a cursor is at or above it; removing a pairing removes its
///   cursor, so a Mac that is gone does not hold the queue. With no cursor, nothing is
///   dropped but by the limits. A Mac whose first `nano_seq` comes after the others have
///   had the entries gets only what is still queued; its harness records the gap.
/// - **On each attach** (and on each `audit-nano` answer) the phone calls `acknowledge` with
///   the chain's `nano_seq`. That raises the cursor, and raises the next `client_seq` to at
///   least `nano_seq + 1`, so a counter restored from an older backup does not number new
///   entries below what a Mac has written (it would skip them as written already). Entries
///   made between such a restore and the next attach may be lost: they took numbers from the
///   old counter. Rare, and accepted, rather than renumbering the queue on attach.
/// - **Resending:** entries stay in the queue until acknowledged, so the same frame may go
///   again (a lost answer, two windows of one Mac: the harness writes each entry once).
/// - **Refusals** (`refused(pairing:detail:)`; the harness refuses a frame whole, and writes
///   none of it): over the rate cap, or the harness unavailable, the phone waits
///   `resendDelay` for that pairing and sends the same frame again. A frame refused for its
///   shape (an entry the harness can't take) is halved, until one entry is left alone; that
///   entry is skipped for that pairing (kept in the queue, in `skipped(for:)`), so one bad
///   entry never holds the rest.
public final class NanoAuditOutbox: @unchecked Sendable {
  /// The most entries kept.
  public static let maxEntries = 2000
  /// The longest an entry is kept, in seconds (14 days).
  public static let maxAge: TimeInterval = 14 * 24 * 60 * 60
  /// The most entries in one frame (`NANO_ENTRIES_MAX`).
  public static let frameMax = 50
  /// How long to wait for a pairing after the harness refused a frame, in seconds.
  public static let resendDelay: TimeInterval = 60

  /// What the queue's file holds.
  private struct Stored: Codable {
    var version: Int = 1
    var clientID: String
    var nextClientSeq: Int
    var entries: [NanoAuditEntry]
    var cursors: [String: Int]
  }

  private let file: URL
  private let now: @Sendable () -> Date
  private let timeZone: TimeZone
  private let onSkip: (@Sendable (_ pairing: String, _ entry: NanoAuditEntry, _ detail: String) -> Void)?
  private let lock = NSLock()
  private var stored: Stored
  /// When to try a pairing again after a refusal; never saved (a relaunch may try at once).
  private var waitUntil: [String: Date] = [:]
  /// A pairing's frame size after a shape refusal; never saved.
  private var frameLimit: [String: Int] = [:]
  /// The first `client_seq` and the size of the latest frame sent to a pairing; never saved.
  private var lastFrame: [String: (first: Int, count: Int)] = [:]
  /// The entries a pairing's harness refused alone, by `client_seq`; never saved.
  private var skippedSeqs: [String: Set<Int>] = [:]

  /// The queue kept in `file`: made, with a new `client_id`, when there is none (or it can't
  /// be read, which starts a queue anew). `now` and `timeZone` set the stamps and the age
  /// limit. `onSkip` is called, outside the queue's lock, when an entry a harness refused alone
  /// is skipped for its Mac: the app writes a local log line there (the Mac's own log will
  /// read the gap as `dropped`, as if the phone had lost it).
  public init(
    file: URL, now: @escaping @Sendable () -> Date = { Date() },
    timeZone: TimeZone = .current,
    onSkip: (@Sendable (_ pairing: String, _ entry: NanoAuditEntry, _ detail: String) -> Void)? = nil
  ) {
    self.file = file
    self.now = now
    self.timeZone = timeZone
    self.onSkip = onSkip
    if let data = try? Data(contentsOf: file),
      let loaded = try? JSONDecoder().decode(Stored.self, from: data),
      !loaded.clientID.isEmpty, loaded.nextClientSeq >= 1
    {
      stored = loaded
    } else {
      stored = Stored(
        clientID: UUID().uuidString.lowercased(), nextClientSeq: 1, entries: [], cursors: [:])
    }
    trim()
  }

  // MARK: What it holds

  /// The install's id, kept for as long as the file is.
  public var clientID: String { locked { stored.clientID } }
  /// The `client_seq` the next entry takes.
  public var nextClientSeq: Int { locked { stored.nextClientSeq } }
  /// The entries waiting, oldest first.
  public var entries: [NanoAuditEntry] { locked { stored.entries } }
  /// The pairings known, with their cursors.
  public var cursors: [String: Int] { locked { stored.cursors } }

  // MARK: Recording

  /// Queues an entry: numbers it, stamps it with the phone's time, trims the queue to its
  /// limits and saves. Returns the entry as queued.
  @discardableResult
  public func record(_ entry: NanoAuditEntry) -> NanoAuditEntry {
    locked {
      var entry = entry
      entry.clientSeq = stored.nextClientSeq
      entry.clientAt = Self.stamp(now(), in: timeZone)
      stored.nextClientSeq += 1
      stored.entries.append(entry)
      trim()
      save()
      return entry
    }
  }

  // MARK: Pairings

  /// Sets the pairings known: one no longer listed is removed, with its cursor. A pairing
  /// gets a cursor only from `acknowledge`, not from being listed.
  public func setPairings(_ ids: [String]) {
    locked {
      let wanted = Set(ids)
      for id in stored.cursors.keys where !wanted.contains(id) { forget(id) }
      dropAcknowledged()
      save()
    }
  }

  /// Removes a pairing and its cursor, so the Mac it was does not hold the queue.
  public func removePairing(_ id: String) {
    locked {
      forget(id)
      dropAcknowledged()
      save()
    }
  }

  /// A harness of `pairing` said, in a chain (on attach, or as the answer to a frame), that
  /// it has written the phone's entries up to `nanoSeq`. Raises the pairing's cursor (never
  /// lowers it), the next `client_seq` to at least `nanoSeq + 1`, and drops what every known
  /// pairing with a cursor has. The first call for a pairing gives it a cursor. Ends a wait
  /// after a refusal, and a halved frame is whole again.
  public func acknowledge(pairing: String, nanoSeq: Int) {
    locked {
      let seq = max(nanoSeq, 0)
      stored.cursors[pairing] = max(stored.cursors[pairing] ?? 0, seq)
      stored.nextClientSeq = max(stored.nextClientSeq, seq + 1)
      waitUntil[pairing] = nil
      frameLimit[pairing] = nil
      lastFrame[pairing] = nil
      dropAcknowledged()
      skippedSeqs[pairing]?.formIntersection(Set(stored.entries.map(\.clientSeq)))
      save()
    }
  }

  /// The harness of `pairing` refused a frame whole (an `audit-error` of kind `nano`, with
  /// its `detail`); nothing was written. Over the rate cap, or with the log off: `frame(for:)`
  /// gives nothing for that pairing for `resendDelay`, then the same entries go again. For
  /// the frame's shape: the next frame is half the size, and a frame of one entry skips that
  /// entry for the pairing.
  public func refused(pairing: String, detail: String) {
    let skipped: NanoAuditEntry? = locked {
      switch NanoAuditRefusal(detail: detail) {
      case .wait:
        waitUntil[pairing] = now().addingTimeInterval(Self.resendDelay)
        return nil
      case .shape:
        guard let sent = lastFrame[pairing] else { return nil }
        lastFrame[pairing] = nil
        if sent.count > 1 {
          frameLimit[pairing] = max(sent.count / 2, 1)
          return nil
        }
        skippedSeqs[pairing, default: []].insert(sent.first)
        frameLimit[pairing] = nil
        return stored.entries.first { $0.clientSeq == sent.first }
      }
    }
    if let skipped { onSkip?(pairing, skipped, detail) }
  }

  /// The `client_seq`s of the entries the harness of `pairing` refused alone: they stay in the
  /// queue but aren't sent to it again (until a relaunch).
  public func skipped(for pairing: String) -> [Int] {
    locked { (skippedSeqs[pairing] ?? []).sorted() }
  }

  // MARK: Sending

  /// The next frame for `pairing`: the entries above its cursor (0 for a pairing with none),
  /// up to `frameMax` (fewer after a shape refusal), in order, leaving out what the pairing
  /// refused alone; nil when there are none, or the pairing is waiting after a refusal. The
  /// same frame comes again until acknowledged.
  public func frame(for pairing: String) -> NanoAuditFrame? {
    locked {
      if let until = waitUntil[pairing], now() < until { return nil }
      trim()
      let cursor = stored.cursors[pairing] ?? 0
      let skip = skippedSeqs[pairing] ?? []
      let due = stored.entries.filter {
        $0.clientSeq > cursor && $0.event != "dropped" && !skip.contains($0.clientSeq)
      }
      guard let first = due.first else { return nil }
      let sent = Array(due.prefix(min(frameLimit[pairing] ?? Self.frameMax, Self.frameMax)))
      lastFrame[pairing] = (first: first.clientSeq, count: sent.count)
      return NanoAuditFrame(clientID: stored.clientID, entries: sent)
    }
  }

  /// Whether `pairing` has entries to send (and is not waiting): `frame(for:) != nil`, for a
  /// caller that only needs to know.
  public func hasEntries(for pairing: String) -> Bool { frame(for: pairing) != nil }

  // MARK: Inside

  private func locked<T>(_ body: () -> T) -> T {
    lock.lock()
    defer { lock.unlock() }
    return body()
  }

  /// Takes a pairing out: its cursor and what is held for it.
  private func forget(_ id: String) {
    stored.cursors[id] = nil
    waitUntil[id] = nil
    frameLimit[id] = nil
    lastFrame[id] = nil
    skippedSeqs[id] = nil
  }

  /// Drops the entries every pairing with a cursor has, when any has one.
  private func dropAcknowledged() {
    guard let floor = stored.cursors.values.min() else { return }
    stored.entries.removeAll { $0.clientSeq <= floor }
  }

  /// Drops what is older than `maxAge`, then the oldest beyond `maxEntries`. The entries are in
  /// the order they were made, so only the front can be past the age limit: it stops at the
  /// first entry that is not (one that doesn't read as a time counts as not), which keeps
  /// each `record` from reading every stamp in the queue. Two edge cases keep an entry past
  /// the limit a while, never drop one that should stay: a clock set back leaves a stale
  /// entry behind a fresh one until the ones in front age out, and a stamp that doesn't read
  /// (only a damaged or old file has one) holds back the stale entries behind it.
  private func trim() {
    let oldest = now().addingTimeInterval(-Self.maxAge)
    let stale = stored.entries.prefix { entry in
      Self.date(entry.clientAt).map { $0 < oldest } ?? false
    }
    stored.entries.removeFirst(stale.count)
    if stored.entries.count > Self.maxEntries {
      stored.entries.removeFirst(stored.entries.count - Self.maxEntries)
    }
  }

  /// Writes a temp file and renames it into place, so a crash leaves the old file or the new
  /// one. A failed save is dropped: the queue is still right in memory, and the next change
  /// saves again.
  private func save() {
    guard let data = try? JSONEncoder().encode(stored) else { return }
    let manager = FileManager.default
    let directory = file.deletingLastPathComponent()
    try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
    let temp = directory.appendingPathComponent(".\(file.lastPathComponent).tmp-\(UUID().uuidString)")
    do {
      try data.write(to: temp)
      if manager.fileExists(atPath: file.path) {
        _ = try manager.replaceItemAt(file, withItemAt: temp)
      } else {
        try manager.moveItem(at: temp, to: file)
      }
    } catch {
      try? manager.removeItem(at: temp)
    }
  }

  // MARK: Times

  /// A time as the entries write it: local, with its offset (`2026-11-24 14:00:03+11:00`).
  public static func stamp(_ date: Date, in timeZone: TimeZone) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ssxxx"
    return formatter.string(from: date)
  }

  /// The time in a stamp; nil when it doesn't read.
  static func date(_ stamp: String) -> Date? {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    var text = stamp
    if let space = text.firstIndex(of: " ") { text.replaceSubrange(space...space, with: "T") }
    return formatter.date(from: text)
  }
}


/// What a refused `audit-nano` frame means for sending again, read from the `audit-error`'s
/// `detail` (the harness's words, as it sent them).
public enum NanoAuditRefusal: Equatable, Sendable {
  /// Nothing is known to be wrong with the frame: over the cap (`over the cap of 300 nanoagent
  /// entries a minute`), the harness can't write (`can't write the audit log: …`), or words
  /// not known. Send it again later.
  case wait
  /// The frame has an entry the harness can't take. Send less of it.
  case shape

  /// A refusal is `shape` only when its words are one of maha's shape errors (fx-microprotocol's
  /// `Nano::shape_error`); anything else waits, so that a harness fault (`can't write the audit
  /// log: …`, the cap) or a wording this build doesn't know never skips good entries. The list
  /// mirrors the shape errors of mitp 6.1.0's `audit.rs`.
  ///
  /// Two of that file's errors are left out on purpose, and wait: `client_id is not a UUID`
  /// and maha's `can't read the entries: …`. Halving the frame can't fix either, and a harness
  /// that fails them (a version mismatch) fails every entry, so waiting loses nothing.
  public init(detail: String) {
    let text = detail.lowercased()
    self = Self.shapePhrases.contains { text.contains($0) } ? .shape : .wait
  }

  /// What the shape errors say: `is not one of …`, `client_seq starts at 1`, `an entry needs a
  /// nano`, `a tool-call needs a tool`, `a push question needs an ask`, `a push question's end
  /// needs an ask`, `client_at is not a date-time with an offset`, and the two that concern the
  /// frame as a whole, which a shorter frame can clear: `client_seq does not rise along the
  /// frame` and `an audit-nano carries at most 50 entries`.
  private static let shapePhrases = [
    "is not one of", "starts at 1", "needs a nano", "needs a tool", "needs an ask",
    "is not a date-time", "does not rise", "carries at most",
  ]
}
