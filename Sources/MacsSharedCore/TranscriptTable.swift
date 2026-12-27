import Foundation

/// How a markdown table's columns share the width, so a narrow table wraps at word
/// boundaries and never breaks a word mid-way (the phone's survey, 19 Nov: "Notifi / catio
/// / ns"). Pure arithmetic on text lengths; the view measures nothing.
///
/// - A column's **minimum** is its longest word in any cell: it never goes narrower.
/// - Its **ideal** is its longest cell on one line.
/// - When every ideal fits, each column gets its ideal plus a share of the spare width,
///   in proportion to the ideals; when only the minimums fit, each gets its minimum plus
///   a share of the rest, in proportion to how much it wants beyond it; when even the
///   minimums do not fit, each column keeps its minimum and the table scrolls sideways.
public enum TranscriptTable {
  /// A column's width, from the characters of its text: a proportional font's average
  /// character is about 0.6 of its size, generous so a word never wraps by a hair.
  public static func charWidth(fontSize: Double) -> Double { fontSize * 0.6 }

  /// How much wider a semibold header's characters are than `charWidth` assumes.
  public static let semiboldWeight = 1.25

  public struct Widths: Equatable, Sendable {
    /// Each column's width, in points.
    public var widths: [Double]
    /// Whether the columns fit in the available width: false means scroll sideways.
    public var fits: Bool

    /// The columns' total width.
    public var total: Double { widths.reduce(0, +) }
  }

  /// The columns' widths for `rows` (every cell's plain text, the header row first),
  /// in `available` points. `cellPadding` is the horizontal padding on each side of a
  /// cell. A non-finite or zero `available` gives the minimums (what a view asks for
  /// when it wants the narrowest the table can be).
  ///
  /// `headerWeight` scales the characters of the first row (the header): it is set in a
  /// bolder, wider face, so a column must be at least as wide as its widest header word at
  /// that weight (a semibold "Queue" is wider than 5 average characters). It defaults to
  /// `semiboldWeight`, so a caller that passes nothing still keeps header words whole.
  ///
  /// `wordWidth`, when given, measures a word in points (`header` says it is in the header
  /// row) and replaces the estimate for a column's minimum: the widest word, as the real
  /// font sets it, never wraps. The ideal still comes from the estimate.
  public static func columnWidths(
    rows: [[String]], available: Double, charWidth: Double, cellPadding: Double,
    headerWeight: Double = semiboldWeight,
    wordWidth: ((_ word: String, _ header: Bool) -> Double)? = nil
  ) -> Widths {
    let count = rows.map(\.count).max() ?? 0
    guard count > 0 else { return Widths(widths: [], fits: true) }
    var minimum = [Double](repeating: 0, count: count)
    var ideal = [Double](repeating: 0, count: count)
    for (index, row) in rows.enumerated() {
      let weight = index == 0 ? max(1, headerWeight) : 1
      for (column, text) in row.enumerated() {
        let estimate = Double(longestWord(in: text)) * charWidth * weight
        let word: Double
        if let wordWidth {
          let measured = words(in: text).map { wordWidth($0, index == 0) }.max() ?? 0
          word = max(measured, 0)
        } else {
          word = estimate
        }
        let line = Double(longestLine(in: text)) * charWidth * weight
        minimum[column] = max(minimum[column], word)
        ideal[column] = max(ideal[column], line)
      }
    }
    let padding = 2 * cellPadding
    minimum = minimum.map { $0 + padding }
    ideal = zip(ideal, minimum).map { max($0 + padding, $1) }

    let minimumTotal = minimum.reduce(0, +)
    let idealTotal = ideal.reduce(0, +)
    guard available.isFinite, available > 0 else {
      return Widths(widths: minimum, fits: true)
    }
    if available >= idealTotal {
      let spare = available - idealTotal
      guard idealTotal > 0 else {
        return Widths(widths: [Double](repeating: available / Double(count), count: count), fits: true)
      }
      let widths = ideal.map { $0 + spare * $0 / idealTotal }
      return Widths(widths: widths, fits: true)
    }
    if available >= minimumTotal {
      let spare = available - minimumTotal
      let want = zip(ideal, minimum).map { $0 - $1 }
      let wantTotal = want.reduce(0, +)
      let widths = zip(minimum, want).map { $0 + spare * $1 / wantTotal }
      return Widths(widths: widths, fits: true)
    }
    return Widths(widths: minimum, fits: false)
  }

  /// The characters of the longest run between spaces, in any line of `text`.
  static func longestWord(in text: String) -> Int {
    text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
      .map(\.count).max() ?? 0
  }

  static func words(in text: String) -> [String] {
    text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).map(String.init)
  }

  /// The characters of the longest line of `text`.
  static func longestLine(in text: String) -> Int {
    text.split(separator: "\n", omittingEmptySubsequences: false).map(\.count).max() ?? 0
  }
}
