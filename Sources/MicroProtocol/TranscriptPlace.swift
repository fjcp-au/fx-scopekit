import Foundation

/// Where a reader left a transcript (fx-agents-arch `2026-11-27-scroll-position-memory-design.md`):
/// following at the bottom, or held at an entry. A view saves one when it goes away
/// (`MicaTranscript.place(at:offset:newAfter:)`) and finds the place again when it comes
/// back (`MicaTranscript.resolve(_:)`), even in a rebuilt transcript.
///
/// An entry is named by its time, not its id: `MicaTranscript` entry ids are local
/// counters, and a rebuilt transcript (a resume, a restart, a reconnect, the app's
/// relaunch of a watch) numbers them afresh. An `Anchor` is the entry's `at` time, its
/// ordinal among the entries of the same time, and an offset into the row.
public enum TranscriptPlace: Hashable, Sendable {
  /// At the bottom, scrolling as new entries arrive. A transcript left following opens
  /// following.
  case following
  /// Scrolled up to read: at `anchor`, with the "N new" count starting after `newAfter`
  /// (the last entry the reader had seen; nil counts nothing new for what the transcript
  /// then holds).
  case held(anchor: Anchor, newAfter: Anchor?)

  /// An entry that has a record time, found again by it.
  public struct Anchor: Hashable, Sendable {
    /// The entry's time (`Entry.at`).
    public var at: Date
    /// Its place among the entries of the same `at`, from 0, in order.
    public var ordinal: Int
    /// How far into the row the top of the screen is, in points; clamped by the view to
    /// the row's height now.
    public var offset: Double

    public init(at: Date, ordinal: Int = 0, offset: Double = 0) {
      self.at = at
      self.ordinal = ordinal
      self.offset = offset
    }
  }

  /// A place found in a transcript.
  public enum Resolved: Hashable, Sendable {
    /// Open at the bottom, following.
    case following
    /// Open held at the entry `entryID`, `offset` into it; the "N new" count starts after
    /// `newAfterEntryID`. `anchorWasEarlier` is true when the anchor is older than the
    /// earliest entry the transcript holds: the place is then the top of what is there
    /// and the view shows the capsule (no loading of earlier entries for it).
    case held(entryID: Int, offset: Double, newAfterEntryID: Int, anchorWasEarlier: Bool)
  }
}

extension MicaTranscript {
  /// The entry that carries the anchor for the row `entryID`: the row itself when it has
  /// a record time (`at`), else the nearest row above it that has one (a live row such as
  /// streaming text or a running shell has none); nil when the row isn't here or none
  /// at or above it has a time.
  public func anchoringEntryID(for entryID: Int) -> Int? {
    guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return nil }
    return entries[...index].last(where: { $0.at != nil })?.id
  }

  /// The anchor of the row at `index` (with `offset`), or of the nearest row above it
  /// that has a time, whose offset then falls to 0 (where in the live row the screen's
  /// top was can't be told from the row above).
  private func anchor(atIndex index: Int, offset: Double) -> TranscriptPlace.Anchor? {
    guard entries.indices.contains(index),
      let at = entries[...index].lastIndex(where: { $0.at != nil })
    else { return nil }
    let time = entries[at].at!
    let ordinal = entries[..<at].filter { $0.at == time }.count
    return TranscriptPlace.Anchor(at: time, ordinal: ordinal, offset: at == index ? offset : 0)
  }

  /// The place "held at the row `entryID`, `offset` into it", with the "N new" count
  /// starting after the row `lastSeenID` (default: the last row now, so nothing is new
  /// yet). Nil when the row isn't here, or no row at or above it has a time to find it
  /// by (the place then falls to the view's opening as today).
  public func place(at entryID: Int, offset: Double = 0, newAfter lastSeenID: Int? = nil)
    -> TranscriptPlace?
  {
    guard let index = entries.firstIndex(where: { $0.id == entryID }),
      let here = anchor(atIndex: index, offset: offset)
    else { return nil }
    let seenIndex =
      lastSeenID.flatMap { id in entries.firstIndex(where: { $0.id == id }) }
      ?? entries.indices.last
    let newAfter = seenIndex.flatMap { anchor(atIndex: $0, offset: 0) }
    return .held(anchor: here, newAfter: newAfter)
  }

  /// Finds the entry `anchor` names: the one with its time and ordinal (the last of them when
  /// the ordinal is past the end, as when the rebuilt transcript has fewer of the same
  /// time); failing an exact time, the last entry at or before it (a live row's arrival
  /// time is not the record's time it comes back with). Nil, with `isEarlier` true, when
  /// the anchor is older than every timed entry here; nil with `isEarlier` false when no
  /// entry has a time.
  private func lookup(_ anchor: TranscriptPlace.Anchor) -> (
    id: Int?, isExact: Bool, isEarlier: Bool
  ) {
    let timed = entries.filter { $0.at != nil }
    guard !timed.isEmpty else { return (nil, false, false) }
    let same = timed.filter { $0.at == anchor.at }
    if !same.isEmpty {
      let pick = same[min(max(anchor.ordinal, 0), same.count - 1)]
      return (pick.id, true, false)
    }
    if let before = timed.last(where: { $0.at! <= anchor.at }) {
      return (before.id, false, false)
    }
    return (nil, false, true)
  }

  /// Finds a saved place in this transcript: `.following` as saved; a held place at its
  /// entry and offset (the offset only when the entry was found by its exact time), with
  /// the "N new" count after the entry saved for it. An anchor older than the earliest
  /// timed entry gives that top entry with `anchorWasEarlier`; the count then starts at
  /// the saved row if it is here, else at the top. An empty transcript, or one with no
  /// timed entry, resolves `.following` (open as today).
  public func resolve(_ place: TranscriptPlace) -> TranscriptPlace.Resolved {
    guard case .held(let anchor, let newAfter) = place, !entries.isEmpty else { return .following }
    let found = lookup(anchor)
    let top = entries.first(where: { $0.at != nil })?.id
    let target: Int
    let earlier: Bool
    if let id = found.id {
      target = id
      earlier = false
    } else if found.isEarlier, let top {
      target = top
      earlier = true
    } else {
      return .following
    }
    let after: Int
    if let newAfter, let id = lookup(newAfter).id {
      after = id
    } else if newAfter != nil, let top {
      after = top
    } else {
      after = entries.last?.id ?? target
    }
    return .held(
      entryID: target, offset: found.isExact && !earlier ? anchor.offset : 0,
      newAfterEntryID: after, anchorWasEarlier: earlier)
  }
}
