import MacsSharedCore
import SwiftUI

// The transcript style's numbers (MacsSharedCore's `TranscriptStyle`) as fonts, colours and
// view modifiers, and the environment value an app sets once from its text-size setting:
//
//   transcript.environment(\.transcriptStyle, TranscriptStyle(bodySize: textSize))
//
// Every shared transcript view below reads it, and an app's own transcript rows should
// too, so the two screens cannot drift (backlog `20261118203259`, the user, 19 Nov).

private struct TranscriptStyleKey: EnvironmentKey {
  static let defaultValue = TranscriptStyle()
}

extension EnvironmentValues {
  /// The transcript's style: its body size sets the second size too.
  public var transcriptStyle: TranscriptStyle {
    get { self[TranscriptStyleKey.self] }
    set { self[TranscriptStyleKey.self] = newValue }
  }
}

private struct TranscriptTextSelectionEnabledKey: EnvironmentKey {
  static let defaultValue = true
}

extension EnvironmentValues {
  /// Whether the shared transcript views let their text be selected (the code block's, and
  /// any other that says so through `transcriptTextSelection()`); on unless an app turns it
  /// off. SwiftUI's `.textSelection(.enabled)` costs each view an AppKit text-interaction
  /// view, which macs's scroll and mouse movement feel, so macs sets this `false` on its
  /// transcript (it copies a block from the context menu instead); isos leaves it on, as it
  /// has no per-block Copy.
  ///
  ///     transcript.environment(\.transcriptTextSelectionEnabled, false)
  public var transcriptTextSelectionEnabled: Bool {
    get { self[TranscriptTextSelectionEnabledKey.self] }
    set { self[TranscriptTextSelectionEnabledKey.self] = newValue }
  }
}

/// Selectable text when `transcriptTextSelectionEnabled` says so; when it doesn't, the
/// content as it is, with no selection modifier at all (not `.disabled`, which still leaves
/// SwiftUI a modifier to resolve).
private struct TranscriptTextSelection: ViewModifier {
  @Environment(\.transcriptTextSelectionEnabled) private var enabled

  @ViewBuilder func body(content: Content) -> some View {
    if enabled {
      content.textSelection(.enabled)
    } else {
      content
    }
  }
}

extension View {
  /// Lets the text be selected, unless the transcript's `transcriptTextSelectionEnabled` is
  /// off. Use it in place of `.textSelection(.enabled)` in a shared transcript view, and in
  /// an app's own transcript rows.
  public func transcriptTextSelection() -> some View {
    modifier(TranscriptTextSelection())
  }
}

extension TranscriptStyle {
  /// Prose: the body size.
  public var body: Font { .system(size: bodySize) }
  /// Quiet text: notices, dividers, metadata.
  public var secondary: Font { .system(size: secondarySize) }
  /// A tool's title, a shell row: the body size, monospaced.
  public var mono: Font { .system(size: bodySize, design: .monospaced) }
  /// Code and tool output: the secondary size, monospaced.
  public var secondaryMono: Font { .system(size: secondarySize, design: .monospaced) }

  /// A heading: the body size, set apart by weight alone.
  public func heading(level: Int) -> Font {
    .system(size: bodySize, weight: Self.headingFontWeight(level: level))
  }

  /// A heading's weight as a SwiftUI weight: the one home of the mapping.
  public static func headingFontWeight(level: Int) -> Font.Weight {
    headingWeight(level: level) == .bold ? .bold : .semibold
  }
}

extension TranscriptStyle.Tone {
  /// The tone's colour.
  public var color: Color {
    switch self {
    case .primary: .primary
    case .secondary: .secondary
    case .accent: .standardBlue
    case .problem: .red
    case .caution: .yellow
    case .added: .green.opacity(0.8)
    }
  }
}

extension Color {
  /// A block's one fill: code, tool output, a quote, a table.
  public static var transcriptBlockFill: Color {
    Color.primary.opacity(TranscriptStyle.blockFillOpacity)
  }

  /// The human's own words' fill: the solid input blue (`humanInput`).
  public static var transcriptHumanFill: Color { .humanInput }

  /// A hairline: a divider, a table's row rule.
  public static var transcriptHairline: Color {
    Color.primary.opacity(TranscriptStyle.hairlineOpacity)
  }
}

extension View {
  /// The one block treatment: the padding, the one fill and the one corner radius, full
  /// width. Code, tool output, a quote, a table share it.
  public func transcriptBlock() -> some View {
    padding(TranscriptStyle.blockPadding)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.transcriptBlockFill, in: .rect(cornerRadius: TranscriptStyle.cornerRadius))
  }

  /// The human's own words: the same shape as a block, filled with the solid input blue
  /// (`Color.humanInput`); the text stays in the primary colour (a whole message in the
  /// accent on pale blue would be hard to read in a light appearance), and `onHumanInput`
  /// is for the chips and cards drawn on the blue.
  public func transcriptHumanBubble() -> some View {
    padding(TranscriptStyle.blockPadding)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.transcriptHumanFill, in: .rect(cornerRadius: TranscriptStyle.cornerRadius))
  }

  /// Colours the view's text by what it means.
  public func transcriptTone(_ tone: TranscriptStyle.Tone) -> some View {
    foregroundStyle(tone.color)
  }
}
