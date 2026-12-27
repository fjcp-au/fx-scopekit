import MacsSharedCore
import SwiftUI

/// The macrospace screen's filter, read as adding on, segment by segment (the user, 27 Nov;
/// design `2026-11-27-cumulative-filter-bar-design.md`): a capsule track of equal
/// segments (Active, Inactive, Files, Hidden; Selected too where a client opts in), filled
/// from the leading edge to the chosen one, like a level bar. Each level shows everything the levels before it show
/// (`SidebarViewMode.lists`), and the label of each names what it adds. Both apps draw it,
/// the Mac's sidebar in place of its AppKit segmented control and the phone's list in
/// place of its picker, so they agree.
///
/// ```swift
/// CumulativeFilterBar(selection: $mode, icons: icons, help: tooltips)
///   .accessibilityIdentifier("view-mode")
/// ```
///
/// - **Tap a segment:** the fill moves to it as the finger goes down, with a short ease-out;
///   the choice then animates as a spring. Tapping the chosen one does nothing.
/// - **Drag:** the fill snaps to the segment under the pointer as the finger moves, from the
///   press on; on release the fill stays where it is until the selection catches up, so
///   it never moves back. On the phone a selection haptic ticks as the finger crosses into
///   another segment.
/// - **VoiceOver:** one adjustable element, label "Show", value `accessibilityValue`;
///   swipe up adds the next level, swipe down takes one away.
/// - **Narrow:** where the words don't fit, the segments show their `icons` instead
///   (when given), and at the last the words shrink to fit.
///
/// The faces are chosen among the label rows alone (`ViewThatFits` asks each for its ideal
/// width, which a `GeometryReader` would answer with whatever it is offered, so the track
/// and the drag sit behind the chosen row, not around it). The drag's arithmetic is
/// `CumulativeFilterSnap`, unit tested.
public struct CumulativeFilterBar: View {
  @Binding public var selection: SidebarViewMode
  /// The levels the bar shows, left to right: the nested ones by default; a client
  /// opts in to Selected by passing `SidebarViewMode.allCases`. A selection outside them
  /// fills no segment, and a tap or drag picks among them only.
  public var levels: [SidebarViewMode]
  /// An SF Symbol name for each level, shown in place of the word where the words don't
  /// fit; none, and the words shrink instead.
  public var icons: [SidebarViewMode: String]
  /// A tooltip for each level (the Mac's `help`).
  public var help: [SidebarViewMode: String]
  /// The fill's colour: the accent colour, or the macrospace's.
  public var fill: Color
  /// The bar's height.
  public var height: CGFloat

  /// The bar's width, as laid out.
  @State private var barWidth: Double = 0
  /// The segment under the finger while it is on the track; nil otherwise.
  @State private var dragIndex: Int?
  /// The segment a release has chosen, held until the selection says so (`onChange` clears
  /// it), so the fill doesn't drop back to the old choice in between.
  @State private var pendingIndex: Int?
  /// Segments the finger has crossed into during drags; each rise is a haptic tick.
  @State private var crossings = 0

  public init(
    selection: Binding<SidebarViewMode>, levels: [SidebarViewMode] = SidebarViewMode.nestedLevels,
    icons: [SidebarViewMode: String] = [:],
    help: [SidebarViewMode: String] = [:], fill: Color = .standardBlue, height: CGFloat = 30
  ) {
    self._selection = selection
    // No repeats (each is a segment, and the ForEach's id), and never none.
    var seen = Set<SidebarViewMode>()
    let unique = levels.filter { seen.insert($0).inserted }
    self.levels = unique.isEmpty ? SidebarViewMode.nestedLevels : unique
    self.icons = icons
    self.help = help
    self.fill = fill
    self.height = height
  }

  /// The chosen segment's index, or -1 (none filled) when the selection isn't in `levels`.
  private var chosenIndex: Int {
    CumulativeFilterSnap.index(of: selection, in: levels) ?? -1
  }

  /// How a segment says its level.
  fileprivate enum Face { case words, icons, shrunkWords }

  public var body: some View {
    let count = levels.count
    let chosen = chosenIndex
    let shown = CumulativeFilterSnap.shownIndex(
      drag: dragIndex, pending: pendingIndex, chosen: chosen)
    ViewThatFits(in: .horizontal) {
      labels(.words, shown: shown)
      if !icons.isEmpty { labels(.icons, shown: shown) }
      labels(.shrunkWords, shown: shown)
    }
    .frame(height: height)
    .background { track(shown: shown, count: count) }
    .clipShape(Capsule())
    .contentShape(Capsule())
    .onGeometryChange(for: Double.self) { Double($0.size.width) } action: { barWidth = $0 }
    .gesture(drag(count: count))
    .onChange(of: selection) { _, _ in pendingIndex = nil }
    #if os(iOS)
      .sensoryFeedback(.selection, trigger: crossings)
    #endif
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Show")
    .accessibilityValue(selection.accessibilityValue)
    .accessibilityAdjustableAction { direction in
      switch direction {
      case .increment: move(by: 1)
      case .decrement: move(by: -1)
      @unknown default: break
      }
    }
  }

  private func move(by delta: Int) {
    let count = levels.count
    let from = CumulativeFilterSnap.index(of: selection, in: levels)
    guard let next = CumulativeFilterSnap.adjusted(from: from, by: delta, count: count) else {
      return
    }
    select(levels[next])
  }

  private func select(_ level: SidebarViewMode) {
    guard level != selection else { return }
    withAnimation(.spring(duration: 0.25)) { selection = level }
  }

  /// The capsule, its fill and the dividers, behind the labels. The fill runs through the
  /// shown segment, whole segments only.
  private func track(shown: Int, count: Int) -> some View {
    let fillWidth = CumulativeFilterSnap.fillWidth(
      throughIndex: shown, width: barWidth, count: count)
    return ZStack(alignment: .leading) {
      Capsule().fill(Color.secondary.opacity(0.18))
      // A selection outside `levels` (shown < 0) fills no segment.
      if shown >= 0 { Capsule().fill(fill).frame(width: CGFloat(fillWidth)) }
      ForEach(0..<(count - 1), id: \.self) { index in
        if CumulativeFilterSnap.showsDivider(after: index, chosen: shown, count: count) {
          Rectangle()
            .fill(Color.secondary.opacity(0.35))
            .frame(width: 1, height: height * 0.5)
            .offset(x: CGFloat(barWidth * Double(index + 1) / Double(count)) - 0.5)
        }
      }
    }
  }

  /// The segments in one face, each as wide as the widest, so the row's ideal width is
  /// what `ViewThatFits` weighs.
  private func labels(_ face: Face, shown: Int) -> some View {
    EqualSegments {
      ForEach(Array(levels.enumerated()), id: \.element) { index, level in
        segment(level, face: face, filled: index <= shown)
      }
    }
  }

  @ViewBuilder
  private func segment(_ level: SidebarViewMode, face: Face, filled: Bool) -> some View {
    let label = Group {
      switch face {
      case .words:
        Text(level.title).lineLimit(1).fixedSize(horizontal: true, vertical: false)
          .padding(.horizontal, 10)
      case .icons:
        Image(systemName: icons[level] ?? "circle").padding(.horizontal, 10)
      case .shrunkWords:
        Text(level.title).lineLimit(1).minimumScaleFactor(0.5)
      }
    }
    .font(.subheadline.weight(.medium))
    .foregroundStyle(filled ? Color.white : Color.secondary)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .contentShape(Rectangle())
    if let tip = help[level] { label.help(tip) } else { label }
  }

  /// A touch down and up is a tap: the segment under it is chosen; the fill moves to that
  /// segment on the press, and a drag moves it segment by segment as the finger crosses.
  /// On release the fill already shows the choice, so the selection is set through `select`,
  /// which animates the list alone.
  private func drag(count: Int) -> some Gesture {
    DragGesture(minimumDistance: 0)
      .onChanged { value in
        let index = CumulativeFilterSnap.index(
          atX: Double(value.location.x), width: barWidth, count: count)
        if index != dragIndex {
          // The touch-down (no segment yet) doesn't tick; each segment entered after does.
          if let previous = dragIndex {
            crossings += CumulativeFilterSnap.crossed(from: previous, to: index).count
          }
          withAnimation(.easeOut(duration: 0.12)) { dragIndex = index }
        }
      }
      .onEnded { value in
        let index = CumulativeFilterSnap.index(
          atX: Double(value.location.x), width: barWidth, count: count)
        let level = levels[index]
        dragIndex = nil
        pendingIndex = nil
        guard level != selection else { return }
        pendingIndex = index
        select(level)
      }
  }
}

/// Lays its subviews out left to right in equal cells. Its ideal width is the widest
/// subview's ideal width times the count, so `ViewThatFits` can tell whether the words fit;
/// given a width, it fills it.
private struct EqualSegments: Layout {
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let ideals = subviews.map { $0.sizeThatFits(.unspecified) }
    let cell = ideals.map(\.width).max() ?? 0
    let tallest = ideals.map(\.height).max() ?? 0
    return CGSize(
      width: proposal.width ?? cell * CGFloat(subviews.count), height: proposal.height ?? tallest)
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    guard !subviews.isEmpty else { return }
    let cell = bounds.width / CGFloat(subviews.count)
    for (index, subview) in subviews.enumerated() {
      subview.place(
        at: CGPoint(x: bounds.minX + cell * CGFloat(index), y: bounds.minY), anchor: .topLeading,
        proposal: ProposedViewSize(width: cell, height: bounds.height))
    }
  }
}
