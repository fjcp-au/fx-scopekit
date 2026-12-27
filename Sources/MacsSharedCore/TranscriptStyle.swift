import Foundation

/// The one transcript style both apps draw (fx-agents-arch backlog `20261118203259`;
/// The user, 19 Nov: "a really clean look: fewer colours, fewer indents, fewer font
/// sizes"; no information lost, but emphasis can go and come back where it earns its
/// place). Pure numbers and names, so the two screens cannot drift and the choices are
/// testable; MacsShared's `TranscriptStyle+SwiftUI` turns them into fonts and colours.
///
/// - **Two font sizes:** the body size (the app's own setting, so the phone's text-size
///   control and the Mac's both still work) and one secondary size, two points smaller,
///   for everything quiet: tool output and code, notices, dividers, metadata.
///   Headings are the body size, set apart by weight (`headingWeight(level:)`).
/// - **One indent step** (`indent`): where anything is nested under something: a tool's
///   expanded body under its title, a nested list, a quote's text. The chevron column
///   plus its gap is exactly one step (`chevronWidth` + `railGap`), so the tool title,
///   the list item text and the answers' text start on one vertical rail.
/// - **Two gaps:** `entryGap` between entries, `innerGap` within one (the blocks of an
///   answer, the lines of a tool's body, the rows of a list).
/// - **One background** for blocks (`blockFillOpacity` of the text colour: code, tool
///   output, quotes, tables) and one for the human's own words (the solid input blue,
///   `humanInputAccentShare` of the accent over the background; MacsShared's
///   `Color.humanInput`); one corner radius.
/// - **Colour only for meaning** (`Tone`): the accent for the human's own words, links
///   and the one default action; red for an error, a refusal or a warning; one
///   cautionary colour, for a call that ran outside the sandbox; and a diff's green.
///   Everything else is the text colour or its grey.
public struct TranscriptStyle: Equatable, Sendable {
  /// The body text size, in points: the app's transcript text size.
  public var bodySize: Double

  /// The default text size when an app sets none: the phone's 15; the Mac's `.callout`
  /// is its own and passes the size it resolves to.
  public static let defaultBodySize = 15.0

  public init(bodySize: Double = TranscriptStyle.defaultBodySize) {
    self.bodySize = bodySize
  }

  /// The one smaller size: tool output, code, notices, dividers, metadata. Two points
  /// below the body, never below 9.
  public var secondarySize: Double { max(9, bodySize - 2) }

  // MARK: Indent and rail

  /// The one indent step, in points.
  public static let indent = 16.0
  /// The width of the chevron column (and of a list marker's).
  public static let chevronWidth = 10.0
  /// The gap between a chevron or a marker and its text; `chevronWidth + railGap` is one
  /// `indent`.
  public static let railGap = 6.0

  // MARK: Gaps

  /// Between two entries of the transcript.
  public static let entryGap = 12.0
  /// Within one entry: between blocks, lines and rows.
  public static let innerGap = 6.0

  // MARK: Blocks

  /// The padding inside a block's background, on every side.
  public static let blockPadding = 8.0
  /// The one corner radius.
  public static let cornerRadius = 8.0
  /// A block's fill: this share of the text colour (code, tool output, quote, table).
  public static let blockFillOpacity = 0.06
  /// The human's own words' old fill: this share of the accent. Unused since the input
  /// blue came back as a solid fill (`humanInputAccentShare`); kept so callers compile.
  @available(*, deprecated, message: "The human's words are filled with the solid Color.humanInput")
  public static let humanFillOpacity = 0.12
  /// The human's input blue is this share of the accent, the rest the screen's background
  /// (the typed cards, the focused composer field, the terminal cursor and the human's
  /// bubble in the transcript all use it).
  public static let humanInputAccentShare = 0.3
  /// One colour channel of the input blue: `accent` and `background` in 0...1.
  public static func humanInputBlend(accent: Double, background: Double) -> Double {
    accent * humanInputAccentShare + background * (1 - humanInputAccentShare)
  }
  /// A hairline (a divider, a table's row rule): this share of the text colour.
  public static let hairlineOpacity = 0.15

  // MARK: Lines

  /// A `TranscriptLine`'s label (`read-file:`) is drawn at this share of the text colour over
  /// the background (variant A of the transcript's simplification, the user 2026-11-26; today's
  /// secondary grey is 0.5): it recedes, so the detail reads.
  public static let lineLabelShare = 0.50
  /// A line's detail (the file, the command) at this share: almost the text colour.
  public static let lineDetailShare = 0.80
  /// Between two consecutive lines, a block of them: 5 points; around a reply, a bubble or a
  /// card `entryGap` stays.
  public static let lineGap = 5.0

  // MARK: Weights

  /// How heavy a heading is: levels 1 and 2 bold, deeper levels semibold. Never a
  /// different size.
  public enum Weight: Equatable, Sendable {
    case regular, semibold, bold
  }

  public static func headingWeight(level: Int) -> Weight {
    level <= 2 ? .bold : .semibold
  }

  // MARK: Colour

  /// What a colour means. A view maps each to a colour; nothing else is coloured.
  public enum Tone: Equatable, Sendable {
    /// The text colour.
    case primary
    /// The quiet grey: secondary text, markers, chevrons, notices.
    case secondary
    /// The accent: the human's own words, links, the one default action.
    case accent
    /// Red: an error, a refusal, a warning.
    case problem
    /// A call that ran outside the sandbox: the one other colour.
    case caution
    /// Green: a diff's added lines, and nothing else.
    case added
  }

  /// A notice's tone: red when it is a problem, else the quiet grey.
  public static func noticeTone(isProblem: Bool) -> Tone {
    isProblem ? .problem : .secondary
  }

  /// A tool row's title tone: the caution colour for a call that ran unsandboxed, the
  /// text colour for the rest (a noted-but-fine tool was green before; the chevron and
  /// the name already say it ran), red for a failed call.
  public static func toolTone(attention: ToolAttention, failed: Bool = false) -> Tone {
    if failed { return .problem }
    return attention == .stop ? .caution : .primary
  }

  /// The tone of an approval's question ("Approve?"): the text colour, so it does not
  /// clash with the accent's Approve button beside it.
  public static let approvalPromptTone = Tone.primary
  /// The tone of the approval's default button.
  public static let approveButtonTone = Tone.accent
  /// The tones of a diff's removed and added lines: the one place red and green stay
  /// together, because the difference is the information.
  public static let diffRemovedTone = Tone.problem
  public static let diffAddedTone = Tone.added
}
