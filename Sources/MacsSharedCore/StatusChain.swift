import Foundation

// The composer's status block (fx-agents-arch `docs/2026-12-03-context-bar-cache-ring-design.md`):
// a chain (`Claude Code › anthropic › large (opus-5-5)`), a context bar and a cache ring. The
// rules for the words and the levels are here, pure and tested; `ComposerStatusView`
// (MacsSharedSwiftUI) draws them for both apps.

/// The chain's words.
public enum StatusChain {
  /// What goes between two steps: a dimmer `›` in the view, two spaces each side.
  public static let separator = "  ›  "

  /// The steps joined by the separator; empty steps are left out; nil for none.
  public static func text(_ steps: [String]) -> String? {
    let kept = steps.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    return kept.isEmpty ? nil : kept.joined(separator: separator)
  }

  /// The model as the config names it, lowercase: the id's last `/` part with a leading
  /// `claude-` dropped (`claude-opus-5-5` is `opus-5-5`; `glm-5p3` stays); nil for none.
  public static func modelName(_ id: String?) -> String? {
    guard let id else { return nil }
    var name = String(id.split(separator: "/", omittingEmptySubsequences: true).last ?? "")
      .trimmingCharacters(in: .whitespaces).lowercased()
    if name.hasPrefix("claude-") { name.removeFirst("claude-".count) }
    return name.isEmpty ? nil : name
  }

  /// `large (opus-5-5)`, `large`, `opus-5-5` or nil. The model goes through `modelName`
  /// (it changes nothing in a name already short).
  public static func tierAndModel(tier: String?, model: String?) -> String? {
    let tier = tier?.trimmingCharacters(in: .whitespaces).nilIfEmpty
    let model = modelName(model)
    switch (tier, model) {
    case (let tier?, let model?): return "\(tier) (\(model))"
    case (let tier?, nil): return tier
    case (nil, let model?): return model
    case (nil, nil): return nil
    }
  }
}

extension String {
  fileprivate var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// How full the context is, as a share of the compaction threshold (100 is when the agent
/// compacts): the bar's colour.
public enum ContextLevel: Equatable, Sendable {
  /// Below 80%: the standard blue.
  case normal
  /// From 80%: orange.
  case high
  /// From 90%: red.
  case full

  public init(percent: Int) {
    self = percent >= 90 ? .full : percent >= 80 ? .high : .normal
  }
}

/// The cache disc: a full pie at the cache's hour, its blue swept away clockwise from twelve
/// o'clock as the hour runs down (item 140512; it replaced the ring of ticks).
public enum CacheRing {
  /// The cache's hour, in seconds.
  public static let hour: TimeInterval = 3600

  /// The part of the hour gone, 0 to 1, with `left` seconds left (1 when cold).
  public static func goneFraction(left: TimeInterval) -> Double {
    min(1, max(0, 1 - left / hour))
  }

  /// The angle of the blue's start, clockwise from twelve o'clock, in degrees: the blue
  /// runs from here round to twelve o'clock. 0 for a full disc, 360 for none.
  public static func sweepStartDegrees(left: TimeInterval) -> Double {
    goneFraction(left: left) * 360
  }

  /// The disc's state: its colour changes as the context bar's do, at 80% and 90% gone.
  public enum Level: Equatable, Sendable {
    case normal, orange, red, cold
  }

  public static func level(left: TimeInterval) -> Level {
    if left <= 0 { return .cold }
    if left <= hour / 10 { return .red }
    if left <= hour / 5 { return .orange }
    return .normal
  }
}

extension CacheRing {
  /// The time beside the disc: whole minutes rounded up, `37 min` (`60 min` for the full hour,
  /// never `0 min` before cold), `<1 min` under a minute, `cold` once past.
  public static func discText(left: TimeInterval) -> String {
    if left <= 0 { return "cold" }
    if left < 60 { return "<1 min" }
    return "\(Int((left / 60).rounded(.up))) min"
  }
}
