import Foundation

/// An agent's own background colour (backlog items 073538 and 053818): a light tint behind
/// its transcript and composer, and a swatch on its row, so the user knows who he is writing
/// to before he sends. Pure and shared, so the Mac and the phone give one agent one name.
///
/// The id is the agent's start stamp (the leading date-time of its folder name), so a
/// rename never changes the colour. A fixed hash picks one of the palette's core names; a
/// pin (`[macroscope.agent-colors]`, stamp to name) wins over the hash and may use an extra.
public enum AgentColor {
  /// The name for an agent: its pin when valid, else the hash of `id` over the core names.
  /// A pin that is not a palette name is ignored.
  public static func name(forID id: String, pins: [String: String] = [:]) -> WindowColor.Name {
    if let pin = pinned(id, pins) { return pin }
    let core = WindowColor.Name.core
    return core[Int(hash(id) % UInt64(core.count))]
  }

  /// What an agent with no pin gets (backlog item 144913): `auto` is the hash, `none` no colour.
  public enum Default: String, Sendable {
    case none
    case auto
  }

  /// The name for an agent, or nil for no colour (144913). A valid pin wins, a name or
  /// `none`; else the default: `none` gives nil, `auto` the hash. A bad pin is ignored,
  /// so under the default `none` it means no colour, not the hash.
  public static func name(
    forID id: String, pins: [String: String], default fallback: Default
  ) -> WindowColor.Name? {
    if let found = pin(id, pins) { return found }
    return fallback == .none ? nil : name(forID: id)
  }

  /// The pin for `id`: `.some(name)`, `.some(nil)` for `none`, nil when there is no pin or
  /// it is not valid. Case and spaces are ignored.
  public static func pin(_ id: String, _ pins: [String: String]) -> WindowColor.Name?? {
    guard let word = pins[id] else { return nil }
    let value = word.trimmingCharacters(in: .whitespaces).lowercased()
    if value == WindowColor.noneWord { return .some(nil) }
    guard let name = WindowColor.Name(rawValue: value), name.isPalette else { return nil }
    return .some(name)
  }

  /// The pinned name for `id`, nil when there is none, it is `none`, or it is not a palette name.
  public static func pinned(_ id: String, _ pins: [String: String]) -> WindowColor.Name? {
    guard let word = pins[id] else { return nil }
    let value = word.trimmingCharacters(in: .whitespaces).lowercased()
    guard let name = WindowColor.Name(rawValue: value), name.isPalette else { return nil }
    return name
  }

  /// The pins that are neither palette names nor `none`, for one logged warning each.
  public static func badPins(_ pins: [String: String]) -> [String] {
    pins.keys.sorted().filter { pin($0, pins) == nil }
  }

  /// FNV-1a, 64 bits, over the id's UTF-8 bytes. Never Swift's `Hasher`, which is random
  /// per launch. The order of `WindowColor.Name.core` is part of the contract: a change
  /// of it recolours every agent.
  public static func hash(_ id: String) -> UInt64 {
    var value: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in id.utf8 {
      value ^= UInt64(byte)
      value &*= 0x0000_0100_0000_01B3
    }
    return value
  }

  // MARK: The tint

  /// How strongly the swatch tints the pane over its plain background: low, so body text
  /// keeps its contrast on every tint.
  public static func tintStrength(dark: Bool) -> Double { dark ? 0.22 : 0.16 }

  /// The pane's tint: the palette swatch laid over the plain background `base` at
  /// `tintStrength`. With `reduceTransparency` or high contrast the app uses `base` itself.
  public static func tint(_ name: WindowColor.Name, over base: RGBA, dark: Bool) -> RGBA? {
    guard let swatch = name.swatch else { return nil }
    return WindowColor.mix(swatch, over: base, strength: tintStrength(dark: dark))
  }

  /// The plain pane backgrounds the contrast is checked against (the system's white, and
  /// its dark window grey).
  public static let plainLight = RGBA(red: 1, green: 1, blue: 1)
  public static let plainDark = RGBA(hex: 0x1E1E1E)

  /// WCAG contrast ratio of two opaque colours.
  public static func contrast(_ first: RGBA, _ second: RGBA) -> Double {
    let one = luminance(first)
    let two = luminance(second)
    return (max(one, two) + 0.05) / (min(one, two) + 0.05)
  }

  private static func luminance(_ color: RGBA) -> Double {
    let linear = { (value: Double) in
      value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue)
  }
}
