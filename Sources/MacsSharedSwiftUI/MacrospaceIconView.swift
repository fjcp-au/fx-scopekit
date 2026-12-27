import MacsShared
import MacsSharedCore
import SwiftUI

/// The macrospace's icon for SwiftUI (chunkier icons design, 30 Nov 2026): three stacked
/// cubes, tinted by the foreground style, sized with the text style so it follows Dynamic Type.
/// Its base size is the outline `cube` symbol's height at that style.
public struct MacrospaceIconView: View {
  public var style: MacrospaceIcon.Style
  /// The roll-up's tone (navigation states design): the icon is tinted by it, filled when on and
  /// an outline when off. Nil leaves the tint to the foreground style.
  public var tone: StatusTone?
  /// Whether the roll-up's look pulses (Starting): the icon fades 1 to `NavMotion.pulse`'s low
  /// point and back, repeating. A drawn image can't use a symbol's pulse effect.
  public var pulses: Bool
  /// False keeps the icon still whatever the look, for the apps' UI tests.
  public var animates: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var dimmed = false
  @ScaledMetric private var side: CGFloat

  public init(
    style: MacrospaceIcon.Style = .outline, tone: StatusTone? = nil,
    textStyle: Font.TextStyle = .body, pulses: Bool = false, animates: Bool = true
  ) {
    self.style = style
    self.tone = tone
    self.pulses = pulses
    self.animates = animates
    _side = ScaledMetric(wrappedValue: Self.baseSize(textStyle), relativeTo: textStyle)
  }

  /// The outline `cube` symbol's height at the text style (default Dynamic Type), so the icon
  /// matches a cube symbol beside it; the table below when the symbol is not found.
  static func baseSize(_ textStyle: Font.TextStyle) -> CGFloat {
    symbolHeight(textStyle) ?? tableSize(textStyle)
  }

  static func symbolHeight(_ textStyle: Font.TextStyle) -> CGFloat? {
    #if os(macOS)
      let style: NSFont.TextStyle
      switch textStyle {
      case .largeTitle: style = .largeTitle
      case .title: style = .title1
      case .title2: style = .title2
      case .title3: style = .title3
      case .headline: style = .headline
      case .body: style = .body
      case .callout: style = .callout
      case .subheadline: style = .subheadline
      case .footnote: style = .footnote
      case .caption: style = .caption1
      case .caption2: style = .caption2
      @unknown default: style = .body
      }
      let symbol = NSImage(systemSymbolName: "cube", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(textStyle: style))
    #else
      let style: UIFont.TextStyle
      switch textStyle {
      case .largeTitle: style = .largeTitle
      case .title: style = .title1
      case .title2: style = .title2
      case .title3: style = .title3
      case .headline: style = .headline
      case .body: style = .body
      case .callout: style = .callout
      case .subheadline: style = .subheadline
      case .footnote: style = .footnote
      case .caption: style = .caption1
      case .caption2: style = .caption2
      @unknown default: style = .body
      }
      // At the default size category, whatever the setting: `@ScaledMetric` does the scaling,
      // so the base must not be scaled already.
      let font = UIFont.preferredFont(
        forTextStyle: style,
        compatibleWith: UITraitCollection(preferredContentSizeCategory: .large))
      let symbol = UIImage(
        systemName: "cube", withConfiguration: UIImage.SymbolConfiguration(font: font))
    #endif
    guard let height = symbol?.size.height, height > 0 else { return nil }
    return height
  }

  /// The text style's size at the default Dynamic Type setting.
  static func tableSize(_ textStyle: Font.TextStyle) -> CGFloat {
    switch textStyle {
    case .largeTitle: 34
    case .title: 28
    case .title2: 22
    case .title3: 20
    case .headline, .body: 17
    case .callout: 16
    case .subheadline: 15
    case .footnote: 13
    case .caption: 12
    case .caption2: 11
    @unknown default: 17
    }
  }

  /// A rolled-up state's icon: its look's tone, filled or outline.
  public init(look: NavLook, textStyle: Font.TextStyle = .body, animates: Bool = true) {
    self.init(
      style: look.filled ? .fill : .outline, tone: look.tone, textStyle: textStyle,
      pulses: look.pulses, animates: animates)
  }

  /// Whether the icon fades now: it pulses, it may animate, and Reduce Motion is off.
  static func isPulsing(pulses: Bool, animates: Bool, reduceMotion: Bool) -> Bool {
    pulses && animates && !reduceMotion
  }

  /// The opacity at the dim or the bright end of the fade.
  static func opacity(pulsing: Bool, dimmed: Bool) -> Double {
    pulsing && dimmed ? NavMotion.pulse.lowOpacity : 1
  }

  public var body: some View {
    let image = MacrospaceIcon.image(pointSize: side, style: style)
    #if os(macOS)
      let icon = Image(nsImage: image)
    #else
      let icon = Image(uiImage: image)
    #endif
    let sized = icon.renderingMode(.template).resizable().frame(width: side, height: side)
    let pulsing = Self.isPulsing(pulses: pulses, animates: animates, reduceMotion: reduceMotion)
    let tinted = tone.map { AnyView(sized.foregroundStyle($0.color)) } ?? AnyView(sized)
    tinted
      .opacity(Self.opacity(pulsing: pulsing, dimmed: dimmed))
      .animation(
        pulsing
          ? .easeInOut(duration: NavMotion.pulse.period / 2).repeatForever(autoreverses: true)
          : .default,
        value: dimmed
      )
      .onAppear { dimmed = pulsing }
      .onChange(of: pulsing) { _, now in dimmed = now }
  }
}
