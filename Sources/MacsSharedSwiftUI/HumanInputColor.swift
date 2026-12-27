import MacsSharedCore
import SwiftUI

#if canImport(AppKit)
  import AppKit
#elseif canImport(UIKit)
  import UIKit
#endif

// The human's input blue, one definition for both apps (it was identical in each): the
// standard blue (`StandardBlue`) at `TranscriptStyle.humanInputAccentShare` over the
// screen's background, as one opaque colour per appearance. The typed-record cards, the focused composer field, the
// terminal's cursor and the human's bubble in the transcript all use it, so they stay the
// same blue. `onHumanInput` is what is drawn on it.

/// The input blue as the platform's own colour type, for what SwiftUI's `Color` cannot
/// reach (a terminal's caret): an `NSColor` on the Mac, a `UIColor` on the phone.
public enum HumanInputColor {
  #if canImport(AppKit)
    /// The input blue. The background it blends with is the text background.
    public static let platform = NSColor(name: nil) { appearance in
      var result = StandardBlue.nsColor
      appearance.performAsCurrentDrawingAppearance {
        let back = NSColor.textBackgroundColor.usingColorSpace(.sRGB) ?? .white
        let accent = StandardBlue.nsColor.usingColorSpace(.sRGB) ?? .systemBlue
        result = NSColor(
          srgbRed: blend(accent.redComponent, back.redComponent),
          green: blend(accent.greenComponent, back.greenComponent),
          blue: blend(accent.blueComponent, back.blueComponent), alpha: 1)
      }
      return result
    }

    /// What is drawn on the input blue: white in a dark appearance; in a light one, where
    /// the blue is pale and white would barely show, the accent.
    public static let onPlatform = NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .white : StandardBlue.nsColor
    }
  #elseif canImport(UIKit)
    /// The input blue. The background it blends with is the system background.
    public static let platform = UIColor { traits in
      let back = UIColor.systemBackground.resolvedColor(with: traits)
      let accent = StandardBlue.uiColor.resolvedColor(with: traits)
      var (br, bg, bb, ba) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
      var (ar, ag, ab, aa) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
      back.getRed(&br, green: &bg, blue: &bb, alpha: &ba)
      accent.getRed(&ar, green: &ag, blue: &ab, alpha: &aa)
      return UIColor(
        red: blend(ar, br), green: blend(ag, bg), blue: blend(ab, bb), alpha: 1)
    }

    /// What is drawn on the input blue: white in a dark appearance, the accent in a light
    /// one (as on the Mac).
    public static let onPlatform = UIColor { traits in
      traits.userInterfaceStyle == .dark ? .white : StandardBlue.uiColor.resolvedColor(with: traits)
    }
  #endif

  private static func blend(_ accent: CGFloat, _ background: CGFloat) -> CGFloat {
    TranscriptStyle.humanInputBlend(accent: Double(accent), background: Double(background))
  }
}

extension Color {
  /// The standard blue (`StandardBlue`): links, filled bars, highlights and flashes. The
  /// accent as the platform's own colour, not a view's `.tint`.
  public static let standardBlue: Color = {
    #if canImport(AppKit)
      Color(nsColor: StandardBlue.nsColor)
    #elseif canImport(UIKit)
      Color(uiColor: StandardBlue.uiColor)
    #else
      Color.accentColor
    #endif
  }()

  /// The human's input blue: the accent at 30% over the background, opaque, per appearance.
  public static let humanInput: Color = {
    #if canImport(AppKit)
      Color(nsColor: HumanInputColor.platform)
    #elseif canImport(UIKit)
      Color(uiColor: HumanInputColor.platform)
    #else
      Color.accentColor.opacity(TranscriptStyle.humanInputAccentShare)
    #endif
  }()

  /// What is drawn on `humanInput`: white in a dark appearance, the accent in a light one.
  public static let onHumanInput: Color = {
    #if canImport(AppKit)
      Color(nsColor: HumanInputColor.onPlatform)
    #elseif canImport(UIKit)
      Color(uiColor: HumanInputColor.onPlatform)
    #else
      Color.primary
    #endif
  }()
}
