import MacsSharedCore
import MicroProtocol
import SwiftUI

/// The cache disc (item 140512; fx-agents-arch `docs/2026-12-03-context-bar-cache-ring-design.md`):
/// about the text's height, the bars' grey track with a full blue pie at the cache's hour. The
/// blue is swept away clockwise from twelve o'clock as the hour runs down, and turns orange
/// from 12 minutes left and red from 6. Once cold it is the empty grey disc with a thin red ring.
public struct CacheRingView: View {
  public var left: TimeInterval
  public var size: CGFloat

  public init(left: TimeInterval, size: CGFloat) {
    self.left = left
    self.size = size
  }

  /// The pie's colour for `level`; `nil` when cold (no pie).
  public static func pieColor(_ level: CacheRing.Level) -> Color? {
    switch level {
    case .normal: .standardBlue
    case .orange: .orange
    case .red: .red
    case .cold: nil
    }
  }

  public var body: some View {
    let level = CacheRing.level(left: left)
    let start = CacheRing.sweepStartDegrees(left: left)
    Canvas { context, canvasSize in
      let rect = CGRect(origin: .zero, size: canvasSize)
      let radius = min(canvasSize.width, canvasSize.height) / 2
      if level == .cold {
        let line = max(1, radius * 0.16)
        let ring = rect.insetBy(dx: line / 2, dy: line / 2)
        context.fill(Path(ellipseIn: ring), with: .color(.secondary.opacity(0.25)))
        context.stroke(Path(ellipseIn: ring), with: .color(.red), lineWidth: line)
        return
      }
      context.fill(Path(ellipseIn: rect), with: .color(.secondary.opacity(0.25)))
      guard let color = Self.pieColor(level) else { return }
      context.fill(Self.piePath(in: rect, startDegrees: start), with: .color(color))
    }
    .frame(width: size, height: size)
  }

  /// The blue: from `startDegrees` clockwise from twelve o'clock round to twelve; the whole
  /// disc at 0.
  static func piePath(in rect: CGRect, startDegrees: Double) -> Path {
    var pie = Path()
    if startDegrees <= 0 {
      pie.addEllipse(in: rect)
      return pie
    }
    let center = CGPoint(x: rect.midX, y: rect.midY)
    // Angles run clockwise on screen from the right (y points down), so `clockwise: false`
    // is the visible clockwise; twelve o'clock is -90 degrees.
    pie.move(to: center)
    pie.addArc(
      center: center, radius: min(rect.width, rect.height) / 2,
      startAngle: .degrees(-90 + startDegrees), endAngle: .degrees(270), clockwise: false)
    pie.closeSubpath()
    return pie
  }
}

/// The composer's status line: the chain, the context bar with `42%`, then the cache disc and
/// its time (`37 min`). On the Mac it is one line, and the chain is cut off with "…" first. On the iPhone
/// it falls back to two lines (the chain above the rest) when one won't fit. A part with
/// nothing known is left out. `live: false` draws the disc once, with no timeline (a hidden pane).
///
/// VoiceOver reads it as one label, in today's words: `Claude Code, anthropic, large
/// (opus-5-5), 62% of context, cache 52m`; the percentage's tooltip says `of context`.
public struct ComposerStatusView: View {
  public var chain: String?
  public var chainHelp: String
  public var contextPercent: Int?
  /// The percent is an estimate, before the first real call: drawn `~38%`.
  public var contextEstimate: Bool
  public var cacheExpiresAt: Date?
  public var live: Bool
  /// The agent's usage limits, drawn first in the tail; nil leaves the part out.
  public var limits: ComposerLimits?

  #if os(iOS)
    @ScaledMetric(relativeTo: .caption) private var discSize: CGFloat = 14
    @ScaledMetric(relativeTo: .caption) private var barWidth: CGFloat = 56
  #else
    private let discSize: CGFloat = 12
    private let barWidth: CGFloat = 56
  #endif

  public init(
    chain: String?, chainHelp: String = "", contextPercent: Int? = nil,
    contextEstimate: Bool = false, cacheExpiresAt: Date? = nil, live: Bool = true,
    limits: ComposerLimits? = nil
  ) {
    self.contextEstimate = contextEstimate
    self.limits = limits
    self.chain = chain
    self.chainHelp = chainHelp
    self.contextPercent = contextPercent
    self.cacheExpiresAt = cacheExpiresAt
    self.live = live
  }

  /// The bar's fill colour for `level`.
  public static func barColor(_ level: ContextLevel) -> Color {
    switch level {
    case .normal: .standardBlue
    case .high: .orange
    case .full: .red
    }
  }

  /// The percentage as the line shows it: `42%`; the tooltip and VoiceOver add `of context`.
  /// An estimate has a `~` in front: `~42%`.
  public static func percentText(_ percent: Int, estimate: Bool = false) -> String {
    "\(estimate ? "~" : "")\(percent)%"
  }

  /// The tooltip and VoiceOver words: `42% of context`, or `about 42% of context` for an estimate.
  public static func contextText(_ percent: Int, estimate: Bool) -> String {
    "\(estimate ? "about " : "")\(percent)% of context"
  }

  /// The block's one VoiceOver label.
  public static func spoken(
    chain: String?, contextPercent: Int?, contextEstimate: Bool = false, cache: CacheCountdown?,
    limits: ComposerLimits? = nil, now: Date = Date()
  ) -> String {
    var parts: [String] = []
    if let chain { parts.append(chain.replacingOccurrences(of: StatusChain.separator, with: ", ")) }
    if let limits { parts.append(limits.spoken(now: now)) }
    if let contextPercent {
      parts.append(contextText(contextPercent, estimate: contextEstimate))
    }
    if let cache { parts.append(cache.text) }
    return parts.joined(separator: ", ")
  }

  public var body: some View {
    // Only the disc and its time tick (`CacheDiscPart`); the line is built once, so its
    // VoiceOver label is as of the last redraw (item 140641).
    block(now: Date())
  }

  private func block(now: Date) -> some View {
    let cache = CacheCountdown(expiresAt: cacheExpiresAt, now: now)
    let left = cacheExpiresAt.map { $0.timeIntervalSince(now) } ?? 0
    return layout(cache: cache, left: left)
      .font(.caption)
      .foregroundStyle(.secondary)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(
        Self.spoken(
          chain: chain, contextPercent: contextPercent, contextEstimate: contextEstimate,
          cache: cache, limits: limits, now: now))
  }

  /// The rest of the line: the bar, its percentage, the disc and its time.
  private func tail(cache: CacheCountdown?, left: TimeInterval, windows: Int = 2) -> some View {
    HStack(spacing: 8) {
      if let limits, windows > 0 { UsageLimitsPart(limits: limits, count: windows) }
      if let contextPercent { contextRow(contextPercent) }
      if cache != nil, let cacheExpiresAt {
        CacheDiscPart(expiresAt: cacheExpiresAt, live: live, discSize: discSize)
      }
    }
    .fixedSize()
  }

  @ViewBuilder
  private func layout(cache: CacheCountdown?, left: TimeInterval) -> some View {
    #if os(iOS)
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) {
          if let chain { chainText(chain).fixedSize() }
          Spacer(minLength: 0)
          tail(cache: cache, left: left)
        }
        VStack(alignment: .leading, spacing: 2) {
          if let chain { chainText(chain) }
          tail(cache: cache, left: left)
        }
        // A small phone at a large text size: one window, then none.
        VStack(alignment: .leading, spacing: 2) {
          if let chain { chainText(chain) }
          tail(cache: cache, left: left, windows: 1)
        }
        VStack(alignment: .leading, spacing: 2) {
          if let chain { chainText(chain) }
          tail(cache: cache, left: left, windows: 0)
        }
      }
    #else
      HStack(spacing: 8) {
        if let chain {
          // Fills the line up to the tail, so the chain is cut off only when it must be.
          chainText(chain).frame(maxWidth: .infinity, alignment: .leading)
        } else {
          Spacer(minLength: 0)
        }
        tail(cache: cache, left: left)
      }
    #endif
  }

  /// The chain as one `Text`, cut off with "…" at the end, with each `›` dimmer than the words.
  private func chainText(_ chain: String) -> some View {
    let steps = chain.components(separatedBy: StatusChain.separator)
    var text = Text("")
    for (index, step) in steps.enumerated() {
      if index > 0 { text = text + Text(StatusChain.separator).foregroundStyle(.tertiary) }
      text = text + Text(step)
    }
    // Lowest priority: when space is short the chain truncates before the bar or the disc.
    return text.lineLimit(1).truncationMode(.tail).layoutPriority(-1).help(chainHelp)
  }

  private func contextRow(_ percent: Int) -> some View {
    HStack(spacing: 6) {
      ZStack(alignment: .leading) {
        Capsule().fill(Color.secondary.opacity(0.25))
        Capsule()
          .fill(Self.barColor(ContextLevel(percent: percent)))
          .frame(width: AgentProgressBar.fillWidth(fraction: Double(percent) / 100, width: barWidth))
      }
      .frame(width: barWidth, height: 4)
      .transaction { $0.animation = nil }
      Text(Self.percentText(percent, estimate: contextEstimate))
        .monospacedDigit()
    }
    .fixedSize()
    .help(Self.contextText(percent, estimate: contextEstimate))
  }
}

/// The cache disc and its time: the only part of the composer's line that ticks, in its own
/// timeline, so a second's tick lays out this and not the whole line (item 140641).
private struct CacheDiscPart: View {
  var expiresAt: Date
  var live: Bool
  var discSize: CGFloat

  var body: some View {
    if live {
      TimelineView(CacheCountdownSchedule(expiresAt: expiresAt)) { context in
        disc(now: context.date)
      }
      .id(expiresAt)
    } else {
      disc(now: Date())
    }
  }

  @ViewBuilder
  private func disc(now: Date) -> some View {
    if let cache = CacheCountdown(expiresAt: expiresAt, now: now) {
      let left = expiresAt.timeIntervalSince(now)
      HStack(spacing: 4) {
        CacheRingView(left: left, size: discSize)
        Text(CacheRing.discText(left: left))
          .font(.caption2.monospacedDigit())
          .foregroundStyle(cache.tone.style)
      }
      .fixedSize()
      .help(cache.text)
    }
  }
}
