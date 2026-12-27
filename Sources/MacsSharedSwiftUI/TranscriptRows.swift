import MacsSharedCore
import SwiftUI

// The rows both transcripts share, in the one style (see `TranscriptStyle`): a chevron, a
// tool's title, a disclosure row that opens an indented body, a notice and a divider. The
// apps keep what is theirs (what a row does when tapped, the file links, the shell's
// status, the approval card) and put it inside these.

/// The one chevron: one size, one grey, in a column one `chevronWidth` wide, so a tool,
/// a shell call and a compaction row all line up.
public struct TranscriptChevron: View {
  public var expanded: Bool
  @Environment(\.transcriptStyle) private var style

  public init(expanded: Bool) { self.expanded = expanded }

  public var body: some View {
    Image(systemName: expanded ? "chevron.down" : "chevron.right")
      .font(.system(size: style.secondarySize, weight: .semibold))
      .foregroundStyle(TranscriptStyle.Tone.secondary.color)
      .frame(width: TranscriptStyle.chevronWidth)
  }
}

/// The one tool-title style, for a tool call and a shell call alike: the name, bold and
/// followed by a colon, then the headline, in the body size monospaced, one line. The
/// tone is the call's (`TranscriptStyle.toolTone`): the text colour, the caution colour
/// for an unsandboxed call, red for a failure.
public struct TranscriptToolTitle<Headline: View>: View {
  public var name: String
  public var tone: TranscriptStyle.Tone
  /// More commands hide behind the expand: a bold `…` follows the headline.
  public var hasMore: Bool
  private let headline: Headline
  @Environment(\.transcriptStyle) private var style

  public init(
    name: String, tone: TranscriptStyle.Tone = .primary, hasMore: Bool = false,
    @ViewBuilder headline: () -> Headline
  ) {
    self.name = name
    self.tone = tone
    self.hasMore = hasMore
    self.headline = headline()
  }

  public var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: TranscriptStyle.railGap) {
      Text("\(name):").bold()
      headline.lineLimit(1).truncationMode(.tail)
      if hasMore { Text("…").bold() }
    }
    .font(style.mono)
    .foregroundStyle(tone.color)
  }
}

extension TranscriptToolTitle where Headline == Text {
  /// A plain-text headline.
  public init(
    name: String, headline: String, tone: TranscriptStyle.Tone = .primary, hasMore: Bool = false
  ) {
    self.init(name: name, tone: tone, hasMore: hasMore) { Text(headline) }
  }
}

/// A row that opens: a chevron and a title, and below it, when open, the body indented one
/// step, its lines one `innerGap` apart in the secondary monospaced size. A tool call, a
/// compaction summary and (with `chevron: false`, which keeps the column) a shell call
/// are all this.
public struct TranscriptDisclosureRow<Title: View, Content: View>: View {
  @Binding public var expanded: Bool
  /// Whether the chevron shows; false keeps its column empty, so the title still lines up.
  public var chevron: Bool
  private let title: Title
  private let content: Content
  @Environment(\.transcriptStyle) private var style

  public init(
    expanded: Binding<Bool>, chevron: Bool = true,
    @ViewBuilder title: () -> Title, @ViewBuilder content: () -> Content
  ) {
    self._expanded = expanded
    self.chevron = chevron
    self.title = title()
    self.content = content()
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: TranscriptStyle.innerGap) {
      Button {
        expanded.toggle()
      } label: {
        HStack(alignment: .firstTextBaseline, spacing: TranscriptStyle.railGap) {
          if chevron {
            TranscriptChevron(expanded: expanded)
          } else {
            Color.clear.frame(width: TranscriptStyle.chevronWidth, height: 1)
          }
          title
          Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      if expanded {
        VStack(alignment: .leading, spacing: TranscriptStyle.innerGap) { content }
          .font(style.secondaryMono)
          .padding(.leading, TranscriptStyle.indent)
      }
    }
  }
}

/// A notice: one line of quiet text, or red when it is a problem (`NoticeStyle.isProblem`).
public struct TranscriptNoticeRow: View {
  public var text: String
  public var isProblem: Bool
  @Environment(\.transcriptStyle) private var style

  public init(_ text: String, isProblem: Bool = false) {
    self.text = text
    self.isProblem = isProblem
  }

  public var body: some View {
    Text(text)
      .font(style.secondary)
      .foregroundStyle(TranscriptStyle.noticeTone(isProblem: isProblem).color)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// A divider (earlier entries, a new conversation): the same quiet text as a notice, with
/// a hairline either side.
public struct TranscriptDividerRow: View {
  public var label: String
  @Environment(\.transcriptStyle) private var style

  public init(_ label: String) { self.label = label }

  public var body: some View {
    HStack(spacing: TranscriptStyle.innerGap * 2) {
      line
      Text(label)
        .font(style.secondary)
        .foregroundStyle(TranscriptStyle.Tone.secondary.color)
        .fixedSize(horizontal: false, vertical: true)
      line
    }
  }

  private var line: some View {
    Color.transcriptHairline.frame(height: 1)
  }
}
