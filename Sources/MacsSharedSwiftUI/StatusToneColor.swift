import MacsSharedCore
import SwiftUI

#if canImport(AppKit)
  import AppKit
#elseif canImport(UIKit)
  import UIKit
#endif

extension StatusTone {
  /// The tone's colour on both screens (the user, 7 Nov): the one mapping, so the Mac's
  /// sidebar and the phone draw a status alike.
  public var color: Color {
    switch self {
    case .attention: .orange
    case .working: .green
    case .idle: Self.mutedBlue
    case .paused: Self.mutedBlue
    case .starting: .yellow
    case .failure: .red
    case .ended: Self.mutedBlue
    case .dormant: Self.mutedBlue
    case .needsYou: Self.needsYouRed
    case .caution: .yellow
    }
  }

  /// The dark red of what needs the human (sRGB 0.80, 0.16, 0.16), as `RowIconPalette` has it.
  static let needsYouRed = Color(.sRGB, red: 0.80, green: 0.16, blue: 0.16, opacity: 1)

  /// Blue that reads as calm rather than as a call to act, on light and dark alike: opaque,
  /// 0.4 of white mixed in (the same as `RowIconPalette`'s idle blue).
  static let mutedBlue = Color.blue.mix(with: .white, by: 0.4, in: .device)
}
