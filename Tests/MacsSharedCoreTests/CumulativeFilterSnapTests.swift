import MacsSharedCore
import Testing

/// The cumulative filter bar's arithmetic: which segment is under a finger, how far the
/// fill runs, which dividers show, and where a VoiceOver swipe goes.
@Suite struct CumulativeFilterSnapTests {
  typealias Snap = CumulativeFilterSnap

  @Test(arguments: [
    (0.0, 0), (99.0, 0), (100.0, 1), (199.9, 1), (200.0, 2), (399.0, 3), (400.0, 3),
    (-30.0, 0), (900.0, 3),
  ])
  func theSegmentUnderTheFinger(_ x: Double, _ expected: Int) {
    #expect(Snap.index(atX: x, width: 400, count: 4) == expected)
  }

  @Test func aDegenerateTrackPicksTheFirst() {
    #expect(Snap.index(atX: 50, width: 0, count: 4) == 0)
    #expect(Snap.index(atX: 50, width: 400, count: 1) == 0)
    #expect(Snap.index(atX: 50, width: 400, count: 0) == 0)
    #expect(Snap.index(atX: .nan, width: 400, count: 4) == 0)
  }

  @Test func theFillRunsThroughTheChosenSegment() {
    #expect(Snap.fillWidth(throughIndex: 0, width: 400, count: 4) == 100)
    #expect(Snap.fillWidth(throughIndex: 1, width: 400, count: 4) == 200)
    #expect(Snap.fillWidth(throughIndex: 3, width: 400, count: 4) == 400)
    #expect(Snap.fillWidth(throughIndex: 9, width: 400, count: 4) == 400, "clamped")
    #expect(Snap.fillWidth(throughIndex: -2, width: 400, count: 4) == 100, "clamped")
    #expect(Snap.fillWidth(throughIndex: 1, width: 0, count: 4) == 0)
  }

  @Test func theDraggedFillFollowsTheFingerWithinTheTrack() {
    #expect(Snap.draggedFillWidth(atX: 250, width: 400, count: 4) == 250)
    #expect(Snap.draggedFillWidth(atX: 10, width: 400, count: 4) == 100, "never below the first")
    #expect(Snap.draggedFillWidth(atX: 700, width: 400, count: 4) == 400)
    #expect(Snap.draggedFillWidth(atX: 1, width: 0, count: 4) == 0)
  }

  /// Release snaps to the segment under the finger, whose fill is a whole segment.
  @Test func releaseSnapsToTheSegmentUnderTheFinger() {
    let released = Snap.index(atX: 250, width: 400, count: 4)
    #expect(released == 2)
    #expect(Snap.fillWidth(throughIndex: released, width: 400, count: 4) == 300)
  }

  @Test func dividersShowOnlyBetweenUnfilledSegments() {
    let shown = (0..<4).map { Snap.showsDivider(after: $0, chosen: 1, count: 4) }
    #expect(shown == [false, false, true, false], "after 2 only: 3 is last, 0 and 1 are filled")
    let none = (0..<4).map { Snap.showsDivider(after: $0, chosen: 3, count: 4) }
    #expect(none == [false, false, false, false])
    let first = (0..<4).map { Snap.showsDivider(after: $0, chosen: 0, count: 4) }
    #expect(first == [false, true, true, false])
  }

  @Test func aVoiceOverSwipeAddsOrTakesAwayALevel() {
    #expect(Snap.adjusted(1, by: 1, count: 4) == 2)
    #expect(Snap.adjusted(1, by: -1, count: 4) == 0)
    #expect(Snap.adjusted(3, by: 1, count: 4) == 3, "no level past the last")
    #expect(Snap.adjusted(0, by: -1, count: 4) == 0)
  }

  @Test func aDragTicksOnceForEachSegmentItCrosses() {
    #expect(Snap.crossed(from: 0, to: 3) == [1, 2, 3])
    #expect(Snap.crossed(from: 3, to: 1) == [2, 1])
    #expect(Snap.crossed(from: 2, to: 2).isEmpty)
  }

  @Test func theShownSegmentIsTheFingersThenThePendingThenTheChosen() {
    // The press: the finger's segment fills at once, before the selection moves.
    #expect(CumulativeFilterSnap.shownIndex(drag: 2, pending: nil, chosen: 0) == 2)
    // A drag across segments follows the finger, whole segments only.
    #expect(CumulativeFilterSnap.shownIndex(drag: 3, pending: nil, chosen: 0) == 3)
    // The release, before the binding updates: the fill holds the released segment.
    #expect(CumulativeFilterSnap.shownIndex(drag: nil, pending: 2, chosen: 0) == 2)
    // After the binding updates (pending cleared): the chosen segment, the same one.
    #expect(CumulativeFilterSnap.shownIndex(drag: nil, pending: nil, chosen: 2) == 2)
    // Nothing held: the selection's own.
    #expect(CumulativeFilterSnap.shownIndex(drag: nil, pending: nil, chosen: 1) == 1)
  }

  @Test func aFillThroughTheShownSegmentIsWholeSegments() {
    let width = 400.0
    #expect(CumulativeFilterSnap.fillWidth(throughIndex: 2, width: width, count: 4) == 300)
    #expect(CumulativeFilterSnap.fillWidth(throughIndex: 0, width: width, count: 4) == 100)
  }

  @Test func aSelectionOutsideTheBarsLevelsHasNoIndex() {
    let nested = SidebarViewMode.nestedLevels
    #expect(CumulativeFilterSnap.index(of: .selected, in: nested) == nil)
    #expect(CumulativeFilterSnap.index(of: .sessions, in: nested) == 0)
    #expect(CumulativeFilterSnap.index(of: .conversations, in: nested) == 3)
  }

  @Test func withSelectedTheBarHasOneMoreSegmentAtTheLeft() {
    let all = SidebarViewMode.allCases
    #expect(CumulativeFilterSnap.index(of: .selected, in: all) == 0)
    #expect(CumulativeFilterSnap.index(of: .sessions, in: all) == 1)
    #expect(CumulativeFilterSnap.index(of: .conversations, in: all) == all.count - 1)
    // Outside the levels no segment is chosen (-1): every divider shows.
    let shown = (0..<3).map { CumulativeFilterSnap.showsDivider(after: $0, chosen: -1, count: 4) }
    #expect(shown == [true, true, true])
  }

  @Test func aVoiceOverStepFromOutsideTheLevels() {
    let snap = CumulativeFilterSnap.self
    #expect(snap.adjusted(from: nil, by: 1, count: 4) == 0, "increment picks the first")
    #expect(snap.adjusted(from: nil, by: -1, count: 4) == nil, "decrement does nothing")
    #expect(snap.adjusted(from: 0, by: -1, count: 4) == 0)
    #expect(snap.adjusted(from: 3, by: 1, count: 4) == 3)
    #expect(snap.adjusted(from: 1, by: 1, count: 4) == 2)
    #expect(snap.adjusted(from: nil, by: 1, count: 0) == nil)
  }

  @Test func theModesAreTheSegmentsInOrder() {
    let levels = SidebarViewMode.nestedLevels
    #expect(levels.count == 4)
    for (index, mode) in levels.enumerated() { #expect(mode.number == index + 1) }
  }
}
