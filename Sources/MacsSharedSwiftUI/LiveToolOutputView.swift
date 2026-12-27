import Foundation
import MacsSharedCore
import SwiftUI

/// A running call's output (fx-microprotocol 1.81.0's `tool-output`) inside its expanded
/// tool row, until the result replaces it: the newest lines only, stdout in the row's
/// grey and stderr in red (the transcript style's problem tone), on the block fill, with a note when lines scrolled off or the harness skipped
/// some (the user, 12 Nov: shown only while the row is expanded). Both screens draw it: the
/// Mac and the iPad with 40 lines, the iPhone with 12.
///
/// Plain values in, not MicroProtocol's `ToolOutputTail`: MicroProtocol depends on this
/// package, so this one can't depend on it. A tail maps across as
/// `LiveToolOutputView(lines: tail.shownLines.map { .init($0.text, isError: $0.stream == .stderr) },
/// linesDropped: tail.linesDropped, bytesDropped: tail.dropped, maxLines: …)`.
public struct LiveToolOutputView: View {
  /// One line of output, and whether stderr wrote it.
  public struct Line: Equatable, Hashable, Sendable {
    public var text: String
    public var isError: Bool

    public init(_ text: String, isError: Bool = false) {
      self.text = text
      self.isError = isError
    }
  }

  /// The Mac's and the iPad's line count.
  public nonisolated static let regularLines = 40
  /// The iPhone's line count.
  public nonisolated static let compactLines = 12

  let lines: [Line]
  let linesDropped: Int
  let bytesDropped: Int
  let maxLines: Int

  /// `lines` oldest first; `linesDropped` lines already went off the top before these,
  /// and the harness skipped `bytesDropped` bytes. Only the newest `maxLines` are drawn.
  public init(lines: [Line], linesDropped: Int = 0, bytesDropped: Int = 0, maxLines: Int = regularLines) {
    self.lines = lines
    self.linesDropped = linesDropped
    self.bytesDropped = bytesDropped
    self.maxLines = maxLines
  }

  @Environment(\.transcriptStyle) private var style

  public var body: some View {
    let shown = Self.shown(lines, maxLines: maxLines)
    VStack(alignment: .leading, spacing: 1) {
      if let note = Self.note(linesDropped: linesDropped + shown.hidden, bytesDropped: bytesDropped) {
        Text(note).foregroundStyle(TranscriptStyle.Tone.secondary.color)
      }
      ForEach(Array(shown.lines.enumerated()), id: \.offset) { _, line in
        Text(line.text.isEmpty ? " " : line.text)
          .foregroundStyle(
            (line.isError ? TranscriptStyle.Tone.problem : TranscriptStyle.Tone.secondary).color)
          .lineLimit(1)
          .truncationMode(.tail)
      }
      HStack(spacing: 4) {
        RunningIndicatorView()
        Text("Running").foregroundStyle(TranscriptStyle.Tone.secondary.color)
      }
    }
    .font(style.secondaryMono)
    .transcriptBlock()
  }

  /// The newest `maxLines` of `lines` (at least one), and how many older ones that hides.
  public nonisolated static func shown(_ lines: [Line], maxLines: Int) -> (lines: [Line], hidden: Int) {
    let keep = max(maxLines, 1)
    guard lines.count > keep else { return (lines, 0) }
    return (Array(lines.suffix(keep)), lines.count - keep)
  }

  /// What the tail leaves out: earlier lines, and output the harness skipped.
  public nonisolated static func note(linesDropped: Int, bytesDropped: Int) -> String? {
    var parts: [String] = []
    if linesDropped > 0 { parts.append("earlier lines not shown") }
    if bytesDropped > 0 {
      parts.append(
        ByteCountFormatter.string(fromByteCount: Int64(bytesDropped), countStyle: .file)
          + " skipped")
    }
    return parts.isEmpty ? nil : "… " + parts.joined(separator: ", ")
  }
}
