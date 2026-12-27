import SwiftUI

/// An agent's own progress as a still bar (`set-progress`, 6.24.0): a track and a fill at
/// `width × fraction`, in the standard blue, which stays blue at half strength when the agent
/// hasn't updated it for a while (`stale`; `HarnessAgentProgress.staleWords` say why). Nothing is drawn without a `fraction` (a label-only
/// progress has no bar).
///
/// It takes the numbers rather than `HarnessAgentProgress`, because `MacsShared` doesn't
/// depend on `MacroHarness`:
///
/// ```swift
/// AgentProgressBar(
///   fraction: progress.fraction, text: progress.spoken, stale: progress.isStale(now: now))
/// ```
///
/// Still on purpose: no `ProgressView` (an `NSProgressIndicator` on the Mac), no animation on
/// the fill, so it redraws only when the summary changes; `stale` follows the row's own `now`.
public struct AgentProgressBar: View {
  public var fraction: Double?
  public var text: String
  public var stale: Bool
  public var width: CGFloat
  public var height: CGFloat

  public init(
    fraction: Double?, text: String = "", stale: Bool = false, width: CGFloat = 36,
    height: CGFloat = 4
  ) {
    self.fraction = fraction
    self.text = text
    self.stale = stale
    self.width = width
    self.height = height
  }

  /// The fill's width for `fraction` (clamped to 0...1) of a bar `width` wide.
  public static func fillWidth(fraction: Double, width: CGFloat) -> CGFloat {
    width * CGFloat(min(1, max(0, fraction)))
  }

  /// The fill's color: the standard blue, stale or not (a stale bar is only fainter, never grey).
  /// `stale` is unused: it is a seam for the test. The apps add `HarnessAgentProgress.staleWords`
  /// to the bar's accessibility value themselves.
  public static func fillColor(stale: Bool) -> Color { Color.standardBlue }

  public var body: some View {
    if let fraction {
      ZStack(alignment: .leading) {
        Capsule().fill(Color.secondary.opacity(0.25))
        Capsule()
          .fill(Self.fillColor(stale: stale))
          .frame(width: Self.fillWidth(fraction: fraction, width: width))
      }
      .frame(width: width, height: height)
      .opacity(stale ? 0.5 : 1)
      .transaction { $0.animation = nil }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Progress")
      .accessibilityValue(text)
    }
  }
}
