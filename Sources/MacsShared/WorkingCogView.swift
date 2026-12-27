import Foundation
import MacsSharedCore
import QuartzCore

#if os(macOS)
  import AppKit
#else
  import UIKit
#endif

/// The working cog, drawn as a Core Animation layer: one cog shows an agent's (or a
/// shell's) state in the sidebar, the transcript's working row and FXIsoscope.
///
/// - `inactive`: grey, still. `idle`: blue, still. `working`: blue, pulsing while it is
///   not moving, and spinning while kicks keep it moving (`WorkingCogMotion`).
/// - It turns only while moving and on screen. Core Animation does the turning: one
///   rotation animation, eased to the stop exactly as `SpinnerPhysics` decays, so the render
///   server moves the cog and the main thread does nothing between kicks. (A timer stepping
///   the cog every 0.15 s would alias against the eight teeth.)
/// - A kick is recorded at its true time, but the animation is re-planned at most every
///   `frameInterval`, so a burst of kicks costs one re-plan.
///
/// The layer holds the motion and no colour policy: a host sets `inactiveColor` and
/// `activeColor`. It is touched on the main thread only.
public final class WorkingCogLayer: CAShapeLayer, @unchecked Sendable {
  /// The seconds between moves of a spinning cog.
  public static let frameInterval: TimeInterval = 0.15
  static let pulseKey = "pulse"
  static let spinKey = "spin"
  static let tickKey = "tick"
  /// The seconds between ticks of a `tool` cog, and how long each step takes.
  static let tickPeriod: TimeInterval = 1
  static let tickStep: TimeInterval = 0.15
  static let teeth = 8
  /// The sign of a clockwise turn: Mac layers have the origin at the bottom left, iOS ones
  /// at the top left.
  #if os(macOS)
    static let clockwise: Double = -1
  #else
    static let clockwise: Double = 1
  #endif

  /// The colour of the `inactive` look.
  public var inactiveColor: CGColor? { didSet { applyColor() } }
  /// The colour of the `idle`, `working` and `tool` looks.
  public var activeColor: CGColor? { didSet { applyColor() } }

  /// The cog's look; changing it stops the motion of a cog that leaves the looks at work.
  public var look: WorkingCogLook = .inactive {
    didSet {
      guard look != oldValue else { return }
      motion.set(look: look, now: Self.clock())
      applyColor()
      refresh()
    }
  }

  /// Whether the cog is on screen: set by the host.
  public var visible = false {
    didSet { if visible != oldValue { refresh() } }
  }

  /// The motion, readable for tests and hosts.
  public private(set) var motion = WorkingCogMotion()

  /// The clock kicks are read on: `Date.now.timeIntervalSinceReferenceDate`, the one
  /// `MicaTranscript`'s `dotTimes` use, so a caller can pass a dot time as it is.
  public static func clock() -> Double { Date.now.timeIntervalSinceReferenceDate }

  /// Fires when the decay is spent, to bring the pulse back.
  private var stopTimer: Timer?
  /// Fires to re-plan a kick that came within `frameInterval` of the last plan.
  private var replanTimer: Timer?
  private var lastPlan = -Double.infinity

  public override init() {
    super.init()
    fillRule = .evenOdd
    strokeColor = nil
    lineWidth = 0
  }

  /// Core Animation copies a layer for its presentation tree through this.
  public override init(layer: Any) {
    super.init(layer: layer)
  }

  public required init?(coder: NSCoder) { nil }

  deinit {
    stopTimer?.invalidate()
    replanTimer?.invalidate()
  }

  /// A kick at `time` on `clock()`'s clock (now by default). Ignored unless working.
  public func kick(at time: Double = WorkingCogLayer.clock()) {
    motion.kick(at: time)
    let now = Self.clock()
    if !visible || now - lastPlan >= Self.frameInterval {
      refresh()
    } else if replanTimer == nil {
      let wait = lastPlan + Self.frameInterval - now
      let timer = Timer(timeInterval: wait, repeats: false) { [weak self] _ in
        self?.replanTimer = nil
        self?.refresh()
      }
      RunLoop.main.add(timer, forMode: .common)
      replanTimer = timer
    }
  }

  /// Starts afresh as another subject's cog: a view reused for a table cell calls this, not
  /// `look` and `kick`, since the layer ignores a kick older than its last one and would
  /// carry the last subject's spin over.
  public func reset(look: WorkingCogLook, lastKick: Double? = nil) {
    motion = WorkingCogMotion(look: look)
    self.look = look
    if let lastKick { motion.kick(at: lastKick) }
    applyColor()
    refresh()
  }

  /// Lays the cog out in `bounds`; call it when the bounds change.
  public func relayout() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    path = Self.cogPath(in: bounds, teeth: Self.teeth)
    CATransaction.commit()
    refresh()
  }

  /// The row icon's gear with a round hole, to fill with the even-odd rule. `teeth` is unused:
  /// the count is `RowIconGeometry`'s.
  static func cogPath(in rect: CGRect, teeth: Int) -> CGPath {
    // The row icon's cog (root 0.74 r, hole 0.4 r), centred in `rect`.
    let size = Double(max(min(rect.width, rect.height), 0))
    let cog = RowIconGeometry.cog(size: size)
    var move = CGAffineTransform(
      translationX: rect.midX - size / 2, y: rect.midY - size / 2)
    return cog.copy(using: &move) ?? cog
  }

  private func applyColor() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    fillColor = look == .inactive ? inactiveColor : activeColor
    CATransaction.commit()
  }

  /// Sets the model rotation to the motion's angle at `time`, in turns.
  private func setRotation(turns: Double) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    transform = CATransform3DMakeRotation(Self.radians(turns), 0, 0, 1)
    CATransaction.commit()
  }

  private static func radians(_ turns: Double) -> CGFloat {
    CGFloat(turns * 2 * Double.pi * clockwise)
  }

  /// Brings the layer to what the look and the screen ask for: a rotation animation while
  /// moving, the pulse while working and still, and a stop timer for the end of the decay.
  private func refresh() {
    let now = Self.clock()
    replanTimer?.invalidate()
    replanTimer = nil
    stopTimer?.invalidate()
    stopTimer = nil
    lastPlan = -Double.infinity
    if visible, motion.isMoving(now: now), let stop = motion.stopsAt {
      lastPlan = now
      spin(from: now, to: stop)
      let timer = Timer(timeInterval: max(stop - now, 0), repeats: false) { [weak self] _ in
        self?.refresh()
      }
      RunLoop.main.add(timer, forMode: .common)
      stopTimer = timer
    } else {
      removeAnimation(forKey: Self.spinKey)
      setRotation(turns: motion.angle(now: now))
    }
    setPulse(visible && motion.pulses(now: now))
    setTick(visible && motion.ticks(now: now))
  }

  /// One rotation animation from where the cog is at `now` to where it stops at `stop`.
  /// The ease (control points 1/3, 2/3, 2/3, 1) is the quadratic travel of a speed that
  /// decays linearly to zero, which is `SpinnerPhysics` from any point of the decay.
  private func spin(from now: Double, to stop: Double) {
    let start = motion.angle(now: now)
    let travel = motion.turns(now: stop) - motion.turns(now: now)
    setRotation(turns: motion.angle(now: stop))
    let spin = CABasicAnimation(keyPath: "transform.rotation.z")
    spin.fromValue = Self.radians(start)
    spin.toValue = Self.radians(start + travel)
    spin.duration = max(stop - now, 0.001)
    spin.timingFunction = CAMediaTimingFunction(controlPoints: 1 / 3, 2 / 3, 2 / 3, 1)
    spin.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 30, preferred: 20)
    add(spin, forKey: Self.spinKey)
  }

  private func setPulse(_ on: Bool) {
    if on {
      guard animation(forKey: Self.pulseKey) == nil else { return }
      let pulse = CABasicAnimation(keyPath: "opacity")
      pulse.fromValue = 1.0
      pulse.toValue = 0.35
      pulse.duration = 0.9
      pulse.autoreverses = true
      pulse.repeatCount = .infinity
      pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      pulse.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 30, preferred: 20)
      pulse.isRemovedOnCompletion = false
      add(pulse, forKey: Self.pulseKey)
    } else {
      removeAnimation(forKey: Self.pulseKey)
    }
  }

  /// The tick of a `tool` cog: once a `tickPeriod` it steps one tooth (1/teeth of a turn) in
  /// `tickStep`, then holds. The animation is additive and cumulative on the rest angle, so
  /// it goes on from wherever the cog rests; a kick removes it (`refresh`).
  private func setTick(_ on: Bool) {
    if on {
      guard animation(forKey: Self.tickKey) == nil else { return }
      let step = Self.radians(1 / Double(Self.teeth))
      let tick = CAKeyframeAnimation(keyPath: "transform.rotation.z")
      tick.values = [CGFloat(0), step, step]
      tick.keyTimes = [0, NSNumber(value: Self.tickStep / Self.tickPeriod), 1]
      tick.timingFunctions = [
        CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .linear),
      ]
      tick.duration = Self.tickPeriod
      tick.isAdditive = true
      tick.isCumulative = true
      tick.repeatCount = .infinity
      tick.isRemovedOnCompletion = false
      tick.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 30, preferred: 20)
      add(tick, forKey: Self.tickKey)
    } else {
      removeAnimation(forKey: Self.tickKey)
    }
  }

  /// Whether the spin, the pulse and the tick are installed (for tests).
  var isSpinning: Bool { animation(forKey: Self.spinKey) != nil }
  var isTicking: Bool { animation(forKey: Self.tickKey) != nil }
  var isPulsing: Bool { animation(forKey: Self.pulseKey) != nil }
}

#if os(macOS)

  /// The working cog as a Mac view: it is on screen while its window is not occluded and
  /// it and its ancestors are not hidden.
  public final class WorkingCogView: NSView {
    public let cog = WorkingCogLayer()
    private let side: CGFloat

    public var look: WorkingCogLook {
      get { cog.look }
      set { cog.look = newValue }
    }

    public init(size: CGFloat = 14) {
      side = size
      super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
      wantsLayer = true
      layer?.addSublayer(cog)
      // An accent colour change does not change the effective appearance.
      NotificationCenter.default.addObserver(
        self, selector: #selector(accentChanged),
        name: NSColor.systemColorsDidChangeNotification, object: nil)
    }

    @objc private func accentChanged(_ note: Notification) { applyColors() }

    public required init?(coder: NSCoder) { nil }

    public override var intrinsicContentSize: NSSize { NSSize(width: side, height: side) }

    /// A kick now (or at `time` on `WorkingCogLayer.clock()`'s clock).
    public func kick(at time: Double = WorkingCogLayer.clock()) { cog.kick(at: time) }

    /// For a reused table cell: forgets the last subject's motion (see `WorkingCogLayer.reset`).
    public func reset(look: WorkingCogLook, lastKick: Double? = nil) {
      cog.reset(look: look, lastKick: lastKick)
    }

    public override func layout() {
      super.layout()
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      cog.bounds = CGRect(origin: .zero, size: bounds.size)
      cog.position = CGPoint(x: bounds.midX, y: bounds.midY)
      CATransaction.commit()
      cog.relayout()
      applyColors()
    }

    public override func viewDidChangeEffectiveAppearance() {
      super.viewDidChangeEffectiveAppearance()
      applyColors()
    }

    private func applyColors() {
      effectiveAppearance.performAsCurrentDrawingAppearance {
        cog.inactiveColor = NSColor.tertiaryLabelColor.cgColor
        cog.activeColor = NSColor.controlAccentColor.cgColor
      }
    }

    // Both fire for an ancestor's hiding too.
    public override func viewDidHide() {
      super.viewDidHide()
      refreshVisible()
    }

    public override func viewDidUnhide() {
      super.viewDidUnhide()
      refreshVisible()
    }

    public override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      NotificationCenter.default.removeObserver(
        self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
      if let window {
        NotificationCenter.default.addObserver(
          self, selector: #selector(occlusionChanged),
          name: NSWindow.didChangeOcclusionStateNotification, object: window)
      }
      refreshVisible()
    }

    @objc private func occlusionChanged(_ note: Notification) { refreshVisible() }

    private func refreshVisible() {
      let onScreen = window?.occlusionState.contains(.visible) ?? false
      cog.visible = onScreen && !isHiddenOrHasHiddenAncestor
    }

    deinit { NotificationCenter.default.removeObserver(self) }
  }

#else

  /// The working cog as an iOS view: it is on screen while it is in a window (Core
  /// Animation pauses the pulse with the app).
  public final class WorkingCogView: UIView {
    public let cog = WorkingCogLayer()
    private let side: CGFloat

    public var look: WorkingCogLook {
      get { cog.look }
      set { cog.look = newValue }
    }

    public init(size: CGFloat = 14) {
      side = size
      super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
      layer.addSublayer(cog)
      registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
        (view: WorkingCogView, _) in view.applyColors()
      }
    }

    public required init?(coder: NSCoder) { nil }

    public override var intrinsicContentSize: CGSize { CGSize(width: side, height: side) }

    /// A kick now (or at `time` on `WorkingCogLayer.clock()`'s clock).
    public func kick(at time: Double = WorkingCogLayer.clock()) { cog.kick(at: time) }

    /// For a reused cell: forgets the last subject's motion (see `WorkingCogLayer.reset`).
    public func reset(look: WorkingCogLook, lastKick: Double? = nil) {
      cog.reset(look: look, lastKick: lastKick)
    }

    public override func layoutSubviews() {
      super.layoutSubviews()
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      cog.bounds = CGRect(origin: .zero, size: bounds.size)
      cog.position = CGPoint(x: bounds.midX, y: bounds.midY)
      CATransaction.commit()
      cog.relayout()
      applyColors()
    }

    private func applyColors() {
      traitCollection.performAsCurrent {
        cog.inactiveColor = UIColor.tertiaryLabel.cgColor
        cog.activeColor = tintColor.cgColor
      }
    }

    public override func didMoveToWindow() {
      super.didMoveToWindow()
      cog.visible = window != nil
    }

    // The tint is not a trait, so a new one arrives here.
    public override func tintColorDidChange() {
      super.tintColorDidChange()
      applyColors()
    }
  }

#endif
