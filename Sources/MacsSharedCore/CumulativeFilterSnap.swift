import Foundation

/// The arithmetic of the cumulative filter bar (`CumulativeFilterBar` in MacsShared; design
/// `2026-11-27-cumulative-filter-bar-design.md`): a track `width` wide split into `count`
/// equal segments, filled from the leading edge to the trailing edge of the chosen one. It
/// is plain numbers, so the drag's snapping is unit tested without a view.
public enum CumulativeFilterSnap {
  /// The index (from 0) of the segment under `x`: clamped, so a drag past either end of
  /// the track picks the first or the last, and a track with no width picks the first.
  public static func index(atX x: Double, width: Double, count: Int) -> Int {
    guard count > 1, width > 0, x.isFinite else { return 0 }
    let raw = Int((x / width * Double(count)).rounded(.down))
    return min(max(raw, 0), count - 1)
  }

  /// The fill's width when the chosen segment is `index`: through the segment's trailing
  /// edge (the whole track for the last).
  public static func fillWidth(throughIndex index: Int, width: Double, count: Int) -> Double {
    guard count > 0, width > 0 else { return 0 }
    let clamped = min(max(index, 0), count - 1)
    return width * Double(clamped + 1) / Double(count)
  }

  /// The segment the bar shows as chosen: the one under a finger on the track (`drag`),
  /// else the one a release chose and the selection hasn't caught up with (`pending`), else
  /// the selection's own (`chosen`). Whole segments only, so the fill never sits between two.
  public static func shownIndex(drag: Int?, pending: Int?, chosen: Int) -> Int {
    drag ?? pending ?? chosen
  }

  /// The fill's width while a finger is at `x`: it follows the finger, but never less than
  /// the first segment (the lowest level is always chosen) nor more than the track.
  /// Not used by the bar since whole segments replaced it; kept as public API (additive
  /// within a major).
  public static func draggedFillWidth(atX x: Double, width: Double, count: Int) -> Double {
    guard count > 0, width > 0, x.isFinite else { return 0 }
    return min(max(x, width / Double(count)), width)
  }

  /// Whether the divider after segment `index` (between it and the next) is drawn: only
  /// between segments that are both unfilled, so the fill reads as one bar.
  public static func showsDivider(after index: Int, chosen: Int, count: Int) -> Bool {
    index >= 0 && index < count - 1 && index > chosen
  }

  /// The index a VoiceOver adjustment (`delta` +1 for increment, -1 for decrement) moves to
  /// from `index`: clamped at both ends, so a swipe past the end changes nothing.
  public static func adjusted(_ index: Int, by delta: Int, count: Int) -> Int {
    guard count > 0 else { return 0 }
    return min(max(index + delta, 0), count - 1)
  }

  /// The index of `level` among the bar's `levels` (the first, should a level be repeated);
  /// nil when the selection is not one of them, so the bar fills no segment.
  public static func index(of level: SidebarViewMode, in levels: [SidebarViewMode]) -> Int? {
    levels.firstIndex(of: level)
  }

  /// Where a VoiceOver adjustment goes from `index` (nil: the selection is outside the
  /// bar's levels): an increment from nil picks the first, a decrement from nil does
  /// nothing (nil), and otherwise as `adjusted`.
  public static func adjusted(from index: Int?, by delta: Int, count: Int) -> Int? {
    guard count > 0 else { return nil }
    guard let index else { return delta > 0 ? 0 : nil }
    return adjusted(index, by: delta, count: count)
  }

  /// The segments crossed from index `from` to index `to` (the haptic's ticks): each one
  /// the finger enters, in order, not counting where it started; empty when it didn't move.
  public static func crossed(from: Int, to: Int) -> [Int] {
    if to > from { return Array((from + 1)...to) }
    if to < from { return Array((to..<from).reversed()) }
    return []
  }
}
