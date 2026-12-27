import MicroProtocol
import SwiftUI

extension UsageGauge.Level {
  /// The colour a window is drawn in: secondary text when normal, orange near the cap, red at it.
  /// One mapping for the status line and the gauge.
  public var color: Color {
    switch self {
    case .normal: .secondary
    case .warning: .orange
    case .error: .red
    }
  }
}

/// The agent's usage limits as the status line draws them (175622): the windows nearest their cap,
/// e.g. `wk 61% · 5h 24%`, each coloured by its own level, or a dimmed `no limits reported`.
/// Redrawn each minute, so a passed reset shows without a new event.
public struct UsageLimitsPart: View {
  public var limits: ComposerLimits
  /// How many windows to show: 2, then 1 on a narrow phone.
  public var count: Int

  public init(limits: ComposerLimits, count: Int = 2) {
    self.limits = limits
    self.count = count
  }

  public var body: some View {
    TimelineView(.everyMinute) { context in
      let lines = limits.compact(count, now: context.date)
      if lines.isEmpty {
        Text(ComposerLimits.notReportedText).foregroundStyle(.tertiary).lineLimit(1)
      } else {
        HStack(spacing: 4) {
          ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
            if index > 0 { Text("·").foregroundStyle(.tertiary) }
            Text(line.compactText).monospacedDigit().foregroundStyle(line.level.color)
          }
        }
        .lineLimit(1)
      }
    }
    .fixedSize()
    .help("Usage limits")
  }
}
