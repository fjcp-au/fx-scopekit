import Foundation

/// A macrospace's window colour (backlog items 20261124012902 and 20261124013616):
/// `[macroscope] color` in the macrospace config, to tell FXMacroscope's windows apart, and
/// the harness's `hello` carries it to FXIsoscope. Shared, moved from macs's
/// `MacsModel`, so the phone draws the Mac's palette. It tints the title-bar
/// band and fills a swatch beside the macrospace's name; nothing else. Pure: a palette
/// name (item 20261124133722, chosen to stay apart for a red-green colour-blind eye)
/// carries its own swatch and its own light and dark band (`Name.swatch`, `band(dark:)`);
/// the app maps an older system name to its system colour (`NSColor.systemRed` and so
/// on), which follows light and dark mode, and draws its band, or a `#hex` one's, with
/// `bandStrength` and `mix`.
///
/// The value is one of `Name`'s, `none`, `#RRGGBB` or `#RRGGBBAA`.
public enum WindowColor: Hashable, Sendable {
  /// A named system colour, as the app's palette draws it in light and dark mode.
  case named(Name)
  /// An sRGB colour as given (components 0...1), its alpha 1 unless `#RRGGBBAA` gave one.
  case rgb(RGBA)

  /// The names: the palette first (its core set, then its extras), then Apple's system
  /// colours, which keep working but are not colour-blind-safe. `yellow` is the palette's.
  public enum Name: String, CaseIterable, Hashable, Sendable {
    case navy, steel, violet, vermilion, yellow, stone, ink
    case magenta, cream
    case red, orange, green, mint, teal, cyan, blue, indigo, purple, pink, brown

    /// The palette's core set: every pair, and each against no colour, clearly apart in
    /// normal vision, deuteranopia and protanopia, light and dark. Use these first.
    public static let core: [Name] = [.navy, .steel, .violet, .vermilion, .yellow, .stone, .ink]
    /// The palette's extras: safe beside the core set, except magenta beside stone and
    /// cream beside yellow.
    public static let extras: [Name] = [.magenta, .cream]

    /// Whether it is one of the palette's (with its own swatch and bands).
    public var isPalette: Bool { swatch != nil }

    /// The palette colour itself (the swatch); nil for a system name.
    public var swatch: RGBA? { Self.palette[self]?.swatch }

    /// The band's own colour in light or dark mode, set per mode so a light colour still
    /// shows in light mode and a dark one in dark; nil for a system name.
    public func band(dark: Bool) -> RGBA? {
      Self.palette[self].map { dark ? $0.dark : $0.light }
    }

    /// The palette's colours (arch/designer-2's palette design, 26 Nov): the swatch, and
    /// the light and dark bands (the swatch at 55% light and 60% dark over the window
    /// background, except stone, ink and cream, set by hand).
    private static let palette: [Name: (swatch: RGBA, light: RGBA, dark: RGBA)] = [
      .navy: (RGBA(hex: 0x332288), RGBA(hex: 0x867DB5), RGBA(hex: 0x332866)),
      .steel: (RGBA(hex: 0x77AADD), RGBA(hex: 0xACC8E4), RGBA(hex: 0x5B7A99)),
      .violet: (RGBA(hex: 0x785EF0), RGBA(hex: 0xAC9EEE), RGBA(hex: 0x5C4CA4)),
      .vermilion: (RGBA(hex: 0xD55E00), RGBA(hex: 0xDF9E6A), RGBA(hex: 0x944C14)),
      .yellow: (RGBA(hex: 0xF0E442), RGBA(hex: 0xEEE88E), RGBA(hex: 0xA49D3C)),
      .stone: (RGBA(hex: 0x9E9E9E), RGBA(hex: 0xB4B4B4), RGBA(hex: 0x7E7E7E)),
      .ink: (RGBA(hex: 0x1B2A41), RGBA(hex: 0x5E6878), RGBA(hex: 0x0E141E)),
      .magenta: (RGBA(hex: 0xDC267F), RGBA(hex: 0xE37FB0), RGBA(hex: 0x982B60)),
      .cream: (RGBA(hex: 0xEEEEBB), RGBA(hex: 0xF6F1BE), RGBA(hex: 0x8C8A6A)),
    ]
  }

  /// The word that means no colour (the window as it was): the default when unset.
  public static let noneWord = "none"

  /// What a value says: `.some(color)`, or `.some(nil)` for `none`; nil when it is none
  /// of the forms (the caller warns and shows no colour). Case and surrounding spaces are
  /// ignored.
  public static func parse(_ text: String) -> WindowColor?? {
    let value = text.trimmingCharacters(in: .whitespaces).lowercased()
    if value == noneWord { return .some(nil) }
    if let name = Name(rawValue: value) { return .some(.named(name)) }
    guard value.hasPrefix("#") else { return nil }
    let hex = value.dropFirst()
    guard hex.count == 6 || hex.count == 8, hex.allSatisfy(\.isHexDigit),
      let number = UInt32(hex, radix: 16)
    else { return nil }
    let word = hex.count == 6 ? number << 8 | 0xFF : number
    let component = { (shift: UInt32) in Double((word >> shift) & 0xFF) / 255 }
    return .some(.rgb(RGBA(red: component(24), green: component(16), blue: component(8), alpha: component(0))))
  }

  /// What a bad value's warning says: the key and the forms it takes, the palette's
  /// names first.
  public static func problem(key: String, value: String) -> String {
    "`\(key) = \"\(value)\"` isn't a window color (one of \(Name.allCases.map(\.rawValue).joined(separator: ", ")), \(noneWord), #RRGGBB or #RRGGBBAA): no color shows"
  }

  // MARK: The band's tint

  /// How strongly a system or `#hex` colour tints the band: 55% over the window
  /// background in light mode, 60% in dark (the palette design: 30% / 35% was too faint
  /// to tell apart), and 60% of that while the window is inactive, so the background
  /// windows are still told apart.
  public static func bandStrength(dark: Bool, active: Bool) -> Double {
    (dark ? 0.60 : 0.55) * (active ? 1 : inactiveShare)
  }

  /// A palette name's band: exactly its own band colour while the window is active (not
  /// mixed, which in floating point needn't give it back), and 60% of the way from the
  /// window background `base` to it while not; nil for a system name.
  public static func paletteBand(_ name: Name, over base: RGBA, dark: Bool, active: Bool) -> RGBA? {
    guard let band = name.band(dark: dark) else { return nil }
    return active ? band : mix(band, over: base, strength: inactiveShare)
  }

  /// The inactive window's share of the active tint.
  public static let inactiveShare = 0.6

  /// `color` laid over `base` at `strength`, scaled by the colour's own alpha; the
  /// result is opaque when `base` is.
  public static func mix(_ color: RGBA, over base: RGBA, strength: Double) -> RGBA {
    let share = min(max(strength * color.alpha, 0), 1)
    let blend = { (top: Double, bottom: Double) in bottom + (top - bottom) * share }
    return RGBA(
      red: blend(color.red, base.red), green: blend(color.green, base.green),
      blue: blend(color.blue, base.blue), alpha: base.alpha)
  }
}

/// An sRGB colour's components, each 0...1.
public struct RGBA: Hashable, Sendable {
  public var red: Double
  public var green: Double
  public var blue: Double
  public var alpha: Double

  public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
    self.red = red
    self.green = green
    self.blue = blue
    self.alpha = alpha
  }

  /// An opaque colour from `0xRRGGBB`.
  public init(hex: UInt32) {
    self.init(
      red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
      blue: Double(hex & 0xFF) / 255)
  }
}
