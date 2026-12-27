import MacsShared
import MacsSharedCore
import SwiftUI

/// A row's icon for SwiftUI (row icons design, 30 Nov 2026): a solid or outlined sparkle or
/// cog in its tone, with a small badge, moving as its look says.
///
/// `lastKick` is the time of the newest event that should turn a working icon, on
/// `Date.now.timeIntervalSinceReferenceDate`'s clock; each change of it is one kick.
/// `selected` is a selected row in a focused window: the icon draws white.
/// `background` is the row's background, which the palette's colours are flattened over (nil
/// leaves them as they are). `topSpeed` is the top speed of a working icon in turns a second:
/// `SpinnerPhysics.shellSpeed` for a shell's cog.
public struct RowIcon: View {
  public var look: RowIconLook
  public var lastKick: Double?
  public var size: CGFloat
  public var selected: Bool
  public var still: Bool
  public var background: RowIconColor?
  public var topSpeed: Double

  public init(
    look: RowIconLook, lastKick: Double? = nil, size: CGFloat = 16, selected: Bool = false,
    still: Bool = false, background: RowIconColor? = nil,
    topSpeed: Double = SpinnerPhysics.fullSpeed
  ) {
    self.look = look
    self.lastKick = lastKick
    self.size = size
    self.selected = selected
    self.still = still
    self.background = background
    self.topSpeed = topSpeed
  }

  public var body: some View {
    Representable(icon: self).frame(width: size, height: size)
  }

  /// Sets the view to this icon's look and settings (what both representables do).
  func apply(to view: RowIconView) {
    view.look = look
    view.selected = selected
    view.still = still
    view.background = background
    view.icon.topSpeed = topSpeed
  }

  #if os(macOS)
    private struct Representable: NSViewRepresentable {
      let icon: RowIcon

      final class Coordinator { var lastKick: Double? }
      func makeCoordinator() -> Coordinator { Coordinator() }

      func makeNSView(context: Context) -> RowIconView { RowIconView(size: icon.size) }

      func updateNSView(_ view: RowIconView, context: Context) {
        icon.apply(to: view)
        let lastKick = icon.lastKick
        if let lastKick, lastKick != context.coordinator.lastKick { view.kick(at: lastKick) }
        context.coordinator.lastKick = lastKick
      }
    }
  #else
    private struct Representable: UIViewRepresentable {
      let icon: RowIcon

      final class Coordinator { var lastKick: Double? }
      func makeCoordinator() -> Coordinator { Coordinator() }

      func makeUIView(context: Context) -> RowIconView { RowIconView(size: icon.size) }

      func updateUIView(_ view: RowIconView, context: Context) {
        icon.apply(to: view)
        let lastKick = icon.lastKick
        if let lastKick, lastKick != context.coordinator.lastKick { view.kick(at: lastKick) }
        context.coordinator.lastKick = lastKick
      }
    }
  #endif
}
