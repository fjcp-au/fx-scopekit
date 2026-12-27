import Foundation
import Testing

@testable import MicroProtocol

/// A reader's place in a transcript (`TranscriptPlace`, `MicaTranscript.place(at:)` and
/// `resolve(_:)`): named by the entry's time, so a rebuilt transcript finds it again.
@MainActor
struct TranscriptPlaceTests {
  private static let stamp = "2026-11-07-101010+1100"
  /// The transcript's clock: after every record time, as a live row's arrival is.
  private static let t0 = "2026-11-27T07:00:00+08:00"
  private static let t1 = "2026-11-26T08:00:00+08:00"
  private static let t2 = "2026-11-26T08:00:05+08:00"
  private static let t3 = "2026-11-26T08:00:09+08:00"
  private static let t4 = "2026-11-26T08:01:00+08:00"

  private static func date(_ at: String) -> Date { TurnUsage.date(fromRecordTime: at)! }

  private func user(_ seq: Int, _ at: String, _ text: String) -> MicaRecordEntry {
    MicaRecordEntry(seq: seq, at: at, body: .user(text: text))
  }

  /// A transcript whose start replay holds `entries`; `padding` live notes come first, so
  /// the entry ids differ from a transcript built without them.
  private func transcript(
    _ entries: [MicaRecordEntry], omitted: Int = 0, padding: Int = 0
  ) -> MicaTranscript {
    let t = MicaTranscript()
    t.now = { Self.date(Self.t0) }
    t.started()
    for index in 0..<padding { t.note("pad \(index)") }
    var messages: [MicaMessage] = [
      .hello(
        protocolVersion: 2, version: "1.70.0",
        features: [MicaFeature.replayRequests, MicaFeature.liveEntries]),
      .historyBegin(conversation: Self.stamp, reason: .start),
    ]
    messages += entries.map { MicaMessage.history($0) }
    messages += [
      .historyDone(omitted: omitted),
      .title(activity: .idle),
      .prompt(percent: 1, provider: "p", conversation: "c"),
    ]
    for message in messages { t.apply(.message(message)) }
    return t
  }

  private func id(of text: String, in t: MicaTranscript) throws -> Int {
    try #require(t.entries.first(where: { $0.content == .submission(text) })).id
  }

  private func held(_ resolved: TranscriptPlace.Resolved) -> (
    entryID: Int, offset: Double, newAfter: Int, earlier: Bool
  )? {
    guard case .held(let entryID, let offset, let newAfter, let earlier) = resolved else {
      return nil
    }
    return (entryID, offset, newAfter, earlier)
  }

  // MARK: Saving

  @Test func aPlaceNamesTheEntryByItsTimeOrdinalAndOffset() throws {
    let t = transcript([user(1, Self.t1, "one"), user(2, Self.t2, "two")])
    let place = try #require(t.place(at: try id(of: "two", in: t), offset: 12))
    guard case .held(let anchor, let newAfter) = place else {
      Issue.record("expected a held place")
      return
    }
    #expect(anchor == TranscriptPlace.Anchor(at: Self.date(Self.t2), ordinal: 0, offset: 12))
    #expect(newAfter != nil, "by default the count starts after the last row")
  }

  @Test func aPlaceForARowThatIsNotHereIsNil() {
    let t = transcript([user(1, Self.t1, "one")])
    #expect(t.place(at: -5) == nil)
  }

  @Test func aRowWithoutATimeAnchorsOnTheRowAboveItAndLosesItsOffset() throws {
    // The omitted note has no record time; the live note above it has its arrival's.
    let t = transcript([user(5, Self.t1, "five")], omitted: 4, padding: 1)
    let note = try #require(
      t.entries.first(where: { $0.content == .status(MicaReplay.omittedNote(4)) }))
    #expect(note.at == nil)
    let place = try #require(t.place(at: note.id, offset: 30))
    guard case .held(let anchor, _) = place else {
      Issue.record("expected a held place")
      return
    }
    #expect(anchor.at == Self.date(Self.t0))
    #expect(anchor.offset == 0, "the offset into a row above says nothing of this one")
  }

  @Test func aRowWithoutATimeAndNoTimedRowAboveItGivesNoPlace() throws {
    let t = transcript([user(5, Self.t1, "five")], omitted: 4)
    let note = try #require(
      t.entries.first(where: { $0.content == .status(MicaReplay.omittedNote(4)) }))
    #expect(t.place(at: note.id, offset: 30) == nil)
  }

  // MARK: Finding

  @Test func followingComesBackFollowing() {
    let t = transcript([user(1, Self.t1, "one")])
    #expect(t.resolve(.following) == .following)
  }

  @Test func anAnchorSurvivesARenumberedTranscript() throws {
    let a = transcript([user(1, Self.t1, "one"), user(2, Self.t2, "two"), user(3, Self.t3, "three")])
    let place = try #require(
      a.place(at: try id(of: "two", in: a), offset: 12, newAfter: try id(of: "three", in: a)))
    let b = transcript(
      [user(1, Self.t1, "one"), user(2, Self.t2, "two"), user(3, Self.t3, "three")], padding: 4)
    #expect(try id(of: "two", in: a) != id(of: "two", in: b), "the ids are local counters")
    let found = try #require(held(b.resolve(place)))
    #expect(found.entryID == (try id(of: "two", in: b)))
    #expect(found.offset == 12)
    #expect(found.newAfter == (try id(of: "three", in: b)))
    #expect(!found.earlier)
  }

  @Test func rowsOfTheSameTimeAreToldApartByOrdinal() throws {
    let rows = [user(1, Self.t1, "a"), user(2, Self.t2, "b"), user(3, Self.t2, "c")]
    let a = transcript(rows)
    let place = try #require(a.place(at: try id(of: "c", in: a)))
    guard case .held(let anchor, _) = place else {
      Issue.record("expected a held place")
      return
    }
    #expect(anchor.ordinal == 1)
    let b = transcript(rows, padding: 2)
    #expect(try #require(held(b.resolve(place))).entryID == (try id(of: "c", in: b)))
  }

  @Test func anOrdinalPastTheEndTakesTheLastRowOfThatTime() throws {
    let a = transcript([user(1, Self.t2, "a"), user(2, Self.t2, "b")])
    let place = try #require(a.place(at: try id(of: "b", in: a)))
    let b = transcript([user(1, Self.t2, "a")])
    #expect(try #require(held(b.resolve(place))).entryID == (try id(of: "a", in: b)))
  }

  @Test func aRowThatIsGoneFallsToTheRowBeforeItWithoutAnOffset() throws {
    let a = transcript([user(1, Self.t1, "one"), user(2, Self.t2, "two"), user(3, Self.t3, "three")])
    let place = try #require(a.place(at: try id(of: "two", in: a), offset: 9))
    let b = transcript([user(1, Self.t1, "one"), user(3, Self.t3, "three")])
    let found = try #require(held(b.resolve(place)))
    #expect(found.entryID == (try id(of: "one", in: b)))
    #expect(found.offset == 0)
    #expect(!found.earlier)
  }

  @Test func anAnchorOlderThanTheHeldEntriesOpensAtTheTopWithTheCapsule() throws {
    let a = transcript([user(1, Self.t1, "one"), user(2, Self.t2, "two"), user(3, Self.t3, "three")])
    let place = try #require(a.place(at: try id(of: "one", in: a), offset: 20))
    let b = transcript([user(2, Self.t2, "two"), user(3, Self.t3, "three")], omitted: 1)
    let found = try #require(held(b.resolve(place)))
    #expect(found.entryID == (try id(of: "two", in: b)), "the top of what is there")
    #expect(found.offset == 0)
    #expect(found.earlier)
  }

  @Test func anEmptyTranscriptResolvesFollowing() {
    let anchor = TranscriptPlace.Anchor(at: Self.date(Self.t1))
    let place = TranscriptPlace.held(anchor: anchor, newAfter: nil)
    #expect(MicaTranscript().resolve(place) == .following)
  }

  @Test func theNewCountStartsAtTheTopWhenItsRowIsOlderThanWhatIsHeld() throws {
    let anchor = TranscriptPlace.Anchor(at: Self.date(Self.t3))
    let older = TranscriptPlace.Anchor(at: Self.date(Self.t1))
    let b = transcript([user(2, Self.t2, "two"), user(3, Self.t3, "three")], omitted: 1)
    let found = try #require(held(b.resolve(.held(anchor: anchor, newAfter: older))))
    #expect(found.entryID == (try id(of: "three", in: b)))
    #expect(found.newAfter == (try id(of: "two", in: b)), "the top timed row")
  }
}
