import QuartzCore
import SwiftUI

#if canImport(AppKit)
  import AppKit
#elseif canImport(UIKit)
  import UIKit
#endif

/// The "still running" mark on a transcript row, turned by Core Animation.
///
/// It replaces an indeterminate `ProgressView().controlSize(.mini)`, which on the Mac draws
/// through AppKit's `NSProgressIndicator`: that redraws on the main thread every display
/// frame, inside a transparency layer (macs's 21 Nov sample of 1.160.0: a core and a third,
/// with WindowServer on top, for as long as one such row was on screen; a working agent has
/// one for most of its time). Here one repeating animation is handed to the render server, so
/// the main thread does nothing while it turns.
///
/// It steps round in `RunningIndicatorLayer.turnSteps` held positions, one turn a second, like
/// the classic Mac spinner (the user, 21 Nov: no spinner needs sixty frames a second), so the
/// render server composes twelve frames a second for it, not sixty.
///
/// It turns only while `live` and on screen (on the Mac, while its window is not occluded
/// and it and its ancestors are not `isHidden`), and otherwise rests as a still ring.
///
/// SwiftUI's `.opacity(0)`, or a pane kept in a `ZStack` under another, does not set
/// `isHidden`, and the view cannot see it: a pane hidden that way must pass `live: false`, or
/// drop the view.
public struct RunningIndicatorView: View {
  /// False when nothing is running any more: the mark stands still.
  public var live: Bool
  public var size: CGFloat

  public init(live: Bool = true, size: CGFloat = 10) {
    self.live = live
    self.size = size
  }

  public var body: some View {
    RunningIndicatorRepresentable(live: live, size: size)
      .frame(width: size, height: size)
  }
}

/// The layers of the mark, shared by the Mac and the iOS hosts: a faint ring and a short
/// arc on a layer that turns. Holds no colour policy: a host sets the two colours.
final class RunningIndicatorLayer: CALayer {
  static let animationKey = "turn"
  static let lineWidth: CGFloat = 1.5
  /// One turn takes this long.
  static let turnDuration: CFTimeInterval = 1
  /// The held positions in one turn: with `turnDuration`, the rate, twelve frames a second.
  static let turnSteps = 12
  /// The frame rates the render server may pick for the animation: the steps' own rate.
  static let frameRates = CAFrameRateRange(minimum: 8, maximum: 12, preferred: 12)
  /// The sign of a clockwise turn: Mac layers have the origin at the bottom left, iOS ones
  /// at the top left.
  #if canImport(AppKit)
    static let clockwise: CGFloat = -1
  #else
    static let clockwise: CGFloat = 1
  #endif

  private let track = CAShapeLayer()
  private let turner = CALayer()
  private let arc = CAShapeLayer()

  /// Whether the arc is turning: set by the host, from `live` and the screen being visible.
  var turning = false {
    didSet { if turning != oldValue { refreshAnimation() } }
  }

  override init() {
    super.init()
    build()
  }

  /// Core Animation copies a layer for its presentation tree through this: the copy takes
  /// the layer's values and needs no sublayers of its own (its stored properties are made
  /// empty), so it does not `build()`.
  override init(layer: Any) {
    super.init(layer: layer)
  }

  required init?(coder: NSCoder) { nil }

  private func build() {
    addSublayer(track)
    addSublayer(turner)
    turner.addSublayer(arc)
    for shape in [track, arc] {
      shape.fillColor = nil
      shape.lineWidth = Self.lineWidth
      shape.lineCap = .round
    }
  }

  /// Lays the ring and the arc out in `bounds`; call it when the bounds change.
  func relayout() {
    let rect = bounds
    let center = CGPoint(x: rect.midX, y: rect.midY)
    let radius = max(min(rect.width, rect.height) / 2 - 1, 0)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let ring = CGMutablePath()
    ring.addArc(center: center, radius: radius, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
    track.path = ring
    turner.bounds = rect
    turner.position = center
    arc.frame = rect
    let part = CGMutablePath()
    part.addArc(
      center: center, radius: radius, startAngle: 0,
      endAngle: 0.4 * .pi * Self.clockwise, clockwise: Self.clockwise < 0)
    arc.path = part
    CATransaction.commit()
  }

  func setColours(ring: CGColor, arc arcColour: CGColor) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    track.strokeColor = ring
    arc.strokeColor = arcColour
    CATransaction.commit()
  }

  private func refreshAnimation() {
    if turning {
      guard turner.animation(forKey: Self.animationKey) == nil else { return }
      let spin = CAKeyframeAnimation(keyPath: "transform.rotation.z")
      let share = 2 * Double.pi / Double(Self.turnSteps) * Double(Self.clockwise)
      spin.values = (0..<Self.turnSteps).map { Double($0) * share }
      spin.calculationMode = .discrete
      spin.preferredFrameRateRange = Self.frameRates
      spin.duration = Self.turnDuration
      spin.repeatCount = .infinity
      spin.isRemovedOnCompletion = false
      turner.add(spin, forKey: Self.animationKey)
    } else {
      turner.removeAnimation(forKey: Self.animationKey)
    }
  }

  /// Whether the turning animation is installed (for tests).
  var isAnimating: Bool { turner.animation(forKey: Self.animationKey) != nil }
  var animation: CAKeyframeAnimation? {
    turner.animation(forKey: Self.animationKey) as? CAKeyframeAnimation
  }
}

#if canImport(AppKit)

  private struct RunningIndicatorRepresentable: NSViewRepresentable {
    var live: Bool
    var size: CGFloat

    func makeNSView(context: Context) -> RunningIndicatorNSView { RunningIndicatorNSView(size: size) }

    func updateNSView(_ view: RunningIndicatorNSView, context: Context) {
      view.live = live
    }
  }

  final class RunningIndicatorNSView: NSView {
    let indicator = RunningIndicatorLayer()
    private let side: CGFloat

    var live = true {
      didSet { if live != oldValue { refreshAnimation() } }
    }

    init(size: CGFloat) {
      side = size
      super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
      wantsLayer = true
      layer?.addSublayer(indicator)
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize { NSSize(width: side, height: side) }

    override func layout() {
      super.layout()
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      indicator.frame = bounds
      CATransaction.commit()
      indicator.relayout()
      applyColours()
    }

    override func viewDidChangeEffectiveAppearance() {
      super.viewDidChangeEffectiveAppearance()
      applyColours()
    }

    private func applyColours() {
      effectiveAppearance.performAsCurrentDrawingAppearance {
        indicator.setColours(
          ring: NSColor.quaternaryLabelColor.cgColor, arc: NSColor.secondaryLabelColor.cgColor)
      }
    }

    // Both fire for an ancestor's hiding too.
    override func viewDidHide() {
      super.viewDidHide()
      refreshAnimation()
    }

    override func viewDidUnhide() {
      super.viewDidUnhide()
      refreshAnimation()
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      NotificationCenter.default.removeObserver(self)
      if let window {
        NotificationCenter.default.addObserver(
          self, selector: #selector(occlusionChanged),
          name: NSWindow.didChangeOcclusionStateNotification, object: window)
      }
      refreshAnimation()
    }

    @objc private func occlusionChanged(_ note: Notification) { refreshAnimation() }

    /// Turning only while live and on screen: an occluded or minimised window, or a hidden
    /// view or ancestor, runs nothing.
    private func refreshAnimation() {
      let visible = window?.occlusionState.contains(.visible) ?? false
      indicator.turning = live && visible && !isHiddenOrHasHiddenAncestor
    }

    deinit { NotificationCenter.default.removeObserver(self) }
  }

#elseif canImport(UIKit)

  private struct RunningIndicatorRepresentable: UIViewRepresentable {
    var live: Bool
    var size: CGFloat

    func makeUIView(context: Context) -> RunningIndicatorUIView { RunningIndicatorUIView(size: size) }

    func updateUIView(_ view: RunningIndicatorUIView, context: Context) {
      view.live = live
    }
  }

  final class RunningIndicatorUIView: UIView {
    let indicator = RunningIndicatorLayer()
    private let side: CGFloat

    var live = true {
      didSet { if live != oldValue { refreshAnimation() } }
    }

    init(size: CGFloat) {
      side = size
      super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
      layer.addSublayer(indicator)
      registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
        (view: RunningIndicatorUIView, _) in view.applyColours()
      }
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: CGSize { CGSize(width: side, height: side) }

    override func layoutSubviews() {
      super.layoutSubviews()
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      indicator.frame = bounds
      CATransaction.commit()
      indicator.relayout()
      applyColours()
    }

    private func applyColours() {
      traitCollection.performAsCurrent {
        indicator.setColours(ring: UIColor.quaternaryLabel.cgColor, arc: UIColor.secondaryLabel.cgColor)
      }
    }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      refreshAnimation()
    }

    /// Turning only while live and in a window (Core Animation pauses it with the app).
    private func refreshAnimation() {
      indicator.turning = live && window != nil
    }
  }

#endif
