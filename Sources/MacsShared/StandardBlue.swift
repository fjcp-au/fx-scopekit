import Foundation

#if os(macOS)
  import AppKit
#else
  import UIKit
#endif

/// The one blue for links, filled bars, highlights and flashes in both apps: the system
/// accent, the blue of selected text (`2026-12-02-standard-blue-design.md`).
/// - On the Mac it is `NSColor.controlAccentColor`; on the phone it is the app's tint, resolved
///   from the traits alone, so a view's `.tint(...)` (isos sets `.orange` in some subtrees)
///   never reaches it.
/// - The pale blue behind the human's own messages is this blue blended over the background
///   (`HumanInputColor`).
/// - It is not the state colours: the navigation icons' blues (`RowIconPalette`,
///   `StatusToneColor`) and the working cog's active colour say "resting or waking", and keep
///   their own.
public enum StandardBlue {
  #if os(macOS)
    /// The standard blue as an `NSColor`.
    public static var nsColor: NSColor { .controlAccentColor }
  #else
    /// The standard blue as a `UIColor`: the tint, resolved from the traits alone.
    public static let uiColor = UIColor { traits in
      UIColor.tintColor.resolvedColor(with: traits)
    }
  #endif
}
