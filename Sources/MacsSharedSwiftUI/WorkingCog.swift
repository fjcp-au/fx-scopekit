import MacsShared
import MacsSharedCore
import SwiftUI

/// The working cog for SwiftUI: a grey still cog (`inactive`), a blue still one (`idle`),
/// or a blue one that pulses and, on each kick, spins and then slows to a stop (`working`).
/// The `tool` look (a call has run a second) is blue too: it spins on a kick as `working`
/// does, and while still ticks one tooth a second instead of pulsing.
///
/// `lastKick` is the time of the newest event that should turn the cog, on
/// `Date.now.timeIntervalSinceReferenceDate`'s clock: pass `MicaTranscript.dotTimes.last`
/// as it is. Each change of it is one kick, read at that time.
public struct WorkingCog: View {
  public var look: WorkingCogLook
  public var lastKick: Double?
  public var size: CGFloat

  public init(look: WorkingCogLook, lastKick: Double? = nil, size: CGFloat = 14) {
    self.look = look
    self.lastKick = lastKick
    self.size = size
  }

  public var body: some View {
    Representable(look: look, lastKick: lastKick, size: size)
      .frame(width: size, height: size)
  }

  #if os(macOS)
    private struct Representable: NSViewRepresentable {
      let look: WorkingCogLook
      let lastKick: Double?
      let size: CGFloat

      final class Coordinator { var lastKick: Double? }
      func makeCoordinator() -> Coordinator { Coordinator() }

      func makeNSView(context: Context) -> WorkingCogView {
        WorkingCogView(size: size)
      }

      func updateNSView(_ view: WorkingCogView, context: Context) {
        view.look = look
        if let lastKick, lastKick != context.coordinator.lastKick { view.kick(at: lastKick) }
        context.coordinator.lastKick = lastKick
      }
    }
  #else
    private struct Representable: UIViewRepresentable {
      let look: WorkingCogLook
      let lastKick: Double?
      let size: CGFloat

      final class Coordinator { var lastKick: Double? }
      func makeCoordinator() -> Coordinator { Coordinator() }

      func makeUIView(context: Context) -> WorkingCogView {
        WorkingCogView(size: size)
      }

      func updateUIView(_ view: WorkingCogView, context: Context) {
        view.look = look
        if let lastKick, lastKick != context.coordinator.lastKick { view.kick(at: lastKick) }
        context.coordinator.lastKick = lastKick
      }
    }
  #endif
}
