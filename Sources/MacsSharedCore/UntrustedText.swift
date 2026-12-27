import Foundation

/// Text a peer sent that a reader shows but must not trust: a name from MICA, say.
/// Shown as it is only after control characters are dropped and it is cut to `max`
/// characters. Pure, so every decoder applies the same rule.
public enum UntrustedText {
  /// The longest account name a reader shows (`is_valid_name`: 1 to 32 characters).
  public static let defaultMax = 32
  /// The longest provider display name a reader shows (`Anthropic API`, `Z.ai`).
  public static let displayNameMax = 64
  /// The longest model id a reader shows: long enough to keep the last `/` segment of
  /// `accounts/fireworks/models/glm-5p3-flash`.
  public static let modelMax = 128

  /// The text without its control characters, cut to `max` characters; nil when nothing
  /// is left (or nothing was sent).
  public static func display(_ raw: String?, max: Int = defaultMax) -> String? {
    guard let raw else { return nil }
    let controls = CharacterSet.controlCharacters
    let kept = String(String.UnicodeScalarView(raw.unicodeScalars.filter { !controls.contains($0) }))
    let cut = String(kept.prefix(max))
    return cut.isEmpty ? nil : cut
  }
}
