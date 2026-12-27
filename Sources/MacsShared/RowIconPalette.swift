import CoreGraphics
import Foundation
import MacsSharedCore

#if os(macOS)
  import AppKit
  public typealias RowIconColor = NSColor
#else
  import UIKit
  public typealias RowIconColor = UIColor
#endif

/// The colours of a row icon: one per tone, as `StatusTone.color` has them in SwiftUI, and the
/// folders' blue. Build it in the view's appearance (`current()`), since a `CGColor` is fixed.
public struct RowIconPalette: Equatable, @unchecked Sendable {
  public var colors: [StatusTone: CGColor]

  public init(colors: [StatusTone: CGColor]) { self.colors = colors }

  public func color(_ tone: StatusTone) -> CGColor {
    colors[tone] ?? CGColor(gray: 0.5, alpha: 1)
  }

  /// Mid grey for every tone, for a layer before a host sets the palette.
  static let fallback = RowIconPalette(
    colors: Dictionary(
      uniqueKeysWithValues: StatusTone.allCases.map { ($0, CGColor(gray: 0.5, alpha: 1)) }))

  /// The blue of the folders in Finder's sidebar, for the filled symbols of the other kinds
  /// of row (a microspace's `cube.fill`). One named colour, so both apps use the same.
  public static let folderBlue = RowIconColor(
    red: 0.33, green: 0.68, blue: 0.95, alpha: 1)

  /// The idle blue: systemBlue with 0.4 of white, opaque (so an idle icon doesn't sink into a
  /// dark row). Call it in the view's appearance, like `current()`.
  static func mutedBlue() -> RowIconColor {
    // An sRGB mix on both platforms (and in `StatusToneColor`), so the idle blue is one colour.
    var (r, g, b, a) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
    #if os(macOS)
      guard let blue = NSColor.systemBlue.usingColorSpace(.sRGB) else { return .systemBlue }
    #else
      let blue = UIColor.systemBlue.resolvedColor(with: UITraitCollection.current)
    #endif
    blue.getRed(&r, green: &g, blue: &b, alpha: &a)
    let mix = { (c: CGFloat) in c * 0.6 + 0.4 }
    #if os(macOS)
      return NSColor(srgbRed: mix(r), green: mix(g), blue: mix(b), alpha: 1)
    #else
      return UIColor(red: mix(r), green: mix(g), blue: mix(b), alpha: 1)
    #endif
  }

  /// The tones' colours as the current appearance gives them: call it inside
  /// `performAsCurrentDrawingAppearance` (Mac) or `traitCollection.performAsCurrent` (iPhone).
  public static func current() -> RowIconPalette { current(over: nil) }

  /// The tones' colours, flattened over `background` (the row's, resolved in the same
  /// appearance): each colour keeps its look but is opaque, since a symbol image applies a
  /// colour's alpha twice. `f*a + b*(1-a)` per channel, in sRGB. With no `background`, or a
  /// colour that is already opaque, the colour is as it is. A selected row's icon is drawn
  /// white by the layer itself (`ink`); hosts pass the row's background here.
  public static func current(over background: RowIconColor?) -> RowIconPalette {
    let base = background?.cgColor
    #if os(macOS)
      let table: [StatusTone: NSColor] = [
        .attention: .systemOrange, .working: .systemGreen,
        .idle: mutedBlue(), .paused: mutedBlue(),
        .starting: .systemYellow, .failure: .systemRed, .ended: mutedBlue(),
        .dormant: mutedBlue(),
        .needsYou: NSColor(srgbRed: 0.80, green: 0.16, blue: 0.16, alpha: 1),
        .caution: .systemYellow,
      ]
    #else
      let table: [StatusTone: UIColor] = [
        .attention: .systemOrange, .working: .systemGreen,
        .idle: mutedBlue(), .paused: mutedBlue(),
        .starting: .systemYellow, .failure: .systemRed, .ended: mutedBlue(),
        .dormant: mutedBlue(),
        .needsYou: UIColor(red: 0.80, green: 0.16, blue: 0.16, alpha: 1),
        .caution: .systemYellow,
      ]
    #endif
    return RowIconPalette(colors: table.mapValues { flatten($0.cgColor, over: base) })
  }

  /// `color` laid over `background` and made opaque; `color` itself when there is no
  /// background or it can't be converted to sRGB.
  static func flatten(_ color: CGColor, over background: CGColor?) -> CGColor {
    guard let background, color.alpha < 1,
      let space = CGColorSpace(name: CGColorSpace.sRGB),
      let f = color.converted(to: space, intent: .defaultIntent, options: nil),
      let b = background.converted(to: space, intent: .defaultIntent, options: nil),
      let fc = f.components, let bc = b.components, fc.count >= 4, bc.count >= 4
    else { return color }
    let a = fc[3]
    let mixed = (0..<3).map { fc[$0] * a + bc[$0] * (1 - a) }
    return CGColor(colorSpace: space, components: mixed + [1]) ?? color
  }
}
