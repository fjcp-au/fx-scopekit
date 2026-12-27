import Foundation

/// A compaction, as a transcript draws it: one quiet row, collapsed by default,
/// `Earlier conversation summarised · 266,842 → 5,623 tokens`, that expands to the
/// summary (fx-agents-arch backlog `20261111051853-compaction-summary-scrollback`,
/// the user's go of 12 Nov). The row is the one marker of the event: the replay's
/// `compaction` entry and MICA's `[compacted: …]` notice fold into it, live and replayed.
/// The figures are left out where unknown; the summary is nil live, since MICA sends a
/// compaction's summary only in a replay. Pure, for the Mac and the phone alike.
public struct CompactionSummary: Equatable, Hashable, Sendable {
  /// The context's size before and after, in tokens, when known.
  public var preTokens: Int?
  public var postTokens: Int?
  /// The figures are estimates (`~`, from the micro loop's notice).
  public var approximate: Bool
  /// The summary, as drawn (markdown); nil when none came (a live compaction).
  public var summary: String?
  /// MICA's `[compacted: …]` notice is folded in: a later one makes a row of its own.
  public var noticeFolded: Bool

  public init(
    preTokens: Int? = nil, postTokens: Int? = nil, approximate: Bool = false,
    summary: String? = nil, noticeFolded: Bool = false
  ) {
    self.preTokens = preTokens
    self.postTokens = postTokens
    self.approximate = approximate
    self.summary = summary
    self.noticeFolded = noticeFolded
  }

  /// The row's words before any figures.
  public static let title = "Earlier conversation summarised"

  /// The row: the title, then the figures when both are known.
  public var text: String {
    guard let figures else { return Self.title }
    return Self.title + " · " + figures
  }

  /// `266,842 → 5,623 tokens`, `~41,250 → ~6,120 tokens`; nil unless both are known.
  public var figures: String? {
    guard let preTokens, let postTokens else { return nil }
    let mark = approximate ? "~" : ""
    return "\(mark)\(Self.grouped(preTokens)) → \(mark)\(Self.grouped(postTokens)) tokens"
  }

  /// Whether the row opens: only when there's a summary to show.
  public var canExpand: Bool { summary != nil }

  /// Why a live row doesn't open (its disclosure greys out rather than going).
  public static let noSummaryHelp =
    "The summary isn't sent live: it shows when this conversation is resumed"

  /// Whether `text` is MICA's compaction notice: `[compacted: 266842 → 5623 tokens]`
  /// (the claude core) or `[compacted: ~41250 -> ~6120 tokens]` (the micro loop). A
  /// `[compacted: …]` line without both figures is no notice: it is drawn as any other.
  public static func isNotice(_ text: String) -> Bool { figures(inNotice: text) != nil }

  /// A row from MICA's notice alone; nil unless `text` is one.
  public init?(notice text: String) {
    guard let (pre, post, approximate) = Self.figures(inNotice: text) else { return nil }
    self.init(
      preTokens: pre, postTokens: post, approximate: approximate, noticeFolded: true)
  }

  /// This row with `notice` folded in: its figures fill any this one lacks.
  public func folding(notice text: String) -> CompactionSummary {
    var folded = self
    folded.noticeFolded = true
    if (preTokens == nil || postTokens == nil), let (pre, post, approximate) = Self.figures(inNotice: text) {
      folded.preTokens = pre
      folded.postTokens = post
      folded.approximate = approximate
    }
    return folded
  }

  /// The before and after token counts a notice gives: `A → B tokens` or `A -> B tokens`,
  /// either marked `~` as an estimate.
  static func figures(inNotice text: String) -> (Int, Int, Bool)? {
    var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard body.hasPrefix("[compacted:"), body.hasSuffix("]") else { return nil }
    body = String(body.dropFirst("[compacted:".count).dropLast())
    guard body.hasSuffix(" tokens") else { return nil }
    body = String(body.dropLast(" tokens".count))
    let arrow = body.contains("→") ? "→" : "->"
    let sides = body.components(separatedBy: arrow).map {
      $0.trimmingCharacters(in: .whitespaces)
    }
    guard sides.count == 2 else { return nil }
    let approximate = sides.contains { $0.hasPrefix("~") }
    let numbers = sides.map { Int($0.drop { $0 == "~" }.filter { $0 != "," }) }
    guard let pre = numbers[0], let post = numbers[1] else { return nil }
    return (pre, post, approximate)
  }

  /// `266842` → `266,842`, the same on every Mac whatever its locale.
  static func grouped(_ value: Int) -> String {
    let digits = String(value.magnitude)
    var out = ""
    for (index, digit) in digits.enumerated() {
      if index > 0, (digits.count - index) % 3 == 0 { out.append(",") }
      out.append(digit)
    }
    return (value < 0 ? "-" : "") + out
  }
}
