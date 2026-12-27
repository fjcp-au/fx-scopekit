import MacsShared
import MacsSharedCore
import MicroProtocol
import SwiftUI

/// A card of text a program or a file produced (item 084235): a heading with a chevron, and
/// below it the text on the one block fill, as markdown or as written in monospace. It starts
/// open, and collapses like a tool row. Its text is never the model's, so the heading says
/// whose it is (`Output of cargo test`, a path).
public struct TranscriptShownCard: View {
  public var label: String
  public var shown: ShownText
  @State private var expanded: Bool
  @Environment(\.transcriptStyle) private var style
  @Environment(\.openURL) private var openURL

  public init(label: String, shown: ShownText, expanded: Bool = true) {
    self.label = label
    self.shown = shown
    self._expanded = State(initialValue: expanded)
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: TranscriptStyle.innerGap) {
      Button {
        expanded.toggle()
      } label: {
        HStack(alignment: .firstTextBaseline, spacing: TranscriptStyle.railGap) {
          TranscriptChevron(expanded: expanded)
          Text(label)
            .font(style.secondary)
            .foregroundStyle(TranscriptStyle.Tone.secondary.color)
            .lineLimit(1)
            .truncationMode(.middle)
          Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      if expanded {
        content
          .transcriptBlock()
          .environment(
            \.openURL,
            OpenURLAction { url in
              guard let target = Self.target(of: url, base: shown.base) else { return .discarded }
              openURL(target)
              return .handled
            })
          .padding(.leading, TranscriptStyle.indent)
      }
    }
  }

  /// Where a link in the card goes: one with a scheme as it is, a relative or `/` link as the
  /// `$/` path it names against `base` (the form an answer's links use); nil when it names no
  /// path in the microspace.
  static func target(of url: URL, base: String?) -> URL? {
    if url.scheme != nil { return url }
    guard let path = ShownLink.resolve(url.relativeString, base: base) else { return nil }
    return path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed).flatMap(URL.init(string:))
  }

  @ViewBuilder private var content: some View {
    switch shown.format {
    case .markdown:
      TranscriptMarkdownView(markdown: shown.text)
    case .text:
      Text(shown.text)
        .font(style.secondaryMono)
        .frame(maxWidth: .infinity, alignment: .leading)
        .transcriptTextSelection()
    }
  }
}
