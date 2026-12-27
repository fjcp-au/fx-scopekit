import CoreGraphics
import Foundation
import MacsSharedCore
import QuartzCore

#if os(macOS)
  import AppKit
#else
  import UIKit
#endif

/// A row's icon, drawn as layers (row icons design, 30 Nov 2026): a solid or outlined shape
/// (the sparkle or the cog) in its tone, a small badge at the bottom right with a ring cut
/// out of the shape around it, and the motion of `look.motion`.
///
/// - The shape sits in a `spinner` layer, which turns and pulses; the badge does not
///   move. A mask on `body`, which holds the spinner, cuts the ring, so the ring stays put
///   while the shape turns.
/// - Motion is `WorkingCogMotion`'s, as the working cog's: a kick spins the shape and decays
///   over five seconds, then it pulses (`pulse`) or steps 1/8 turn a second (`tick`); `spin`
///   (a starting worker) turns smoothly and steadily. It moves only while `visible`.
/// - Nothing moves under Reduce Motion or `still`: a working icon then shows four short rays
///   instead (`raysShown`).
/// - The host sets `palette` in the view's appearance, and `visible`, `reduceMotion` and
///   `still`. It is touched on the main thread only.
public final class RowIconLayer: CALayer, @unchecked Sendable {
  /// The seconds between moves of a spinning icon.
  public static let frameInterval: TimeInterval = 0.15
  static let spinKey = "spin"
  static let pulseKey = "pulse"
  static let tickKey = "tick"
  static let steadyKey = "steady"
  /// The seconds a steady `spin` takes for a turn.
  static let steadyPeriod: TimeInterval = 2
  static let tickPeriod: TimeInterval = 1
  static let tickStep: TimeInterval = 0.15
  /// A tick, and the cog's step of one tooth, are 1/8 turn.
  static let tickTurn = 1.0 / 8
  /// The faded opacity of the pulse.
  static let lowOpacity = 0.35
  /// The sign of a clockwise turn: Mac layers have the origin at the bottom left.
  #if os(macOS)
    static let clockwise: Double = -1
    private static let flips = true
  #else
    static let clockwise: Double = 1
    private static let flips = false
  #endif

  /// Holds the spinner, and the badge's cut-out as its mask.
  public let body = CALayer()
  /// Turns and pulses: the shape and the rays.
  public let spinner = CALayer()
  public let glyph = CAShapeLayer()
  public let rays = CAShapeLayer()
  /// The badge's symbol.
  public let badgeLayer = CALayer()
  private let cutOut = CAShapeLayer()
  /// The mask of a bare mark: the box, less the mark's own shape grown (its halo).
  private let haloMask = CALayer()

  public var look = RowIconLook(shape: .sparkle, tone: .idle) {
    didSet {
      guard look != oldValue else { return }
      motion.set(look: motionLook, now: Self.clock())
      update()
      refresh()
    }
  }

  public var palette = RowIconPalette.fallback {
    didSet { if palette != oldValue { update() } }
  }

  /// A selected row in a focused window: the icon is white, its badge glyph and motion as
  /// they were.
  public var selected = false {
    didSet { if selected != oldValue { update() } }
  }

  /// Whether the icon is on screen: set by the host. It moves only then.
  public var visible = false {
    didSet { if visible != oldValue { refresh() } }
  }

  /// Reduce Motion is on: nothing moves.
  public var reduceMotion = false {
    didSet { if reduceMotion != oldValue { update(); refresh() } }
  }

  /// The host holds it still (under UI tests): it draws as under Reduce Motion.
  public var still = false {
    didSet { if still != oldValue { update(); refresh() } }
  }

  /// A new backing scale redraws the badge's bitmap.
  public override var contentsScale: CGFloat {
    didSet { if contentsScale != oldValue { update() } }
  }

  /// The motion, readable for tests and hosts.
  public private(set) var motion = WorkingCogMotion()

  /// The top speed of a kick's spin, in turns a second: the sparkle's default is one, and
  /// a shell's cog takes half. Changing it starts the motion afresh.
  public var topSpeed = SpinnerPhysics.fullSpeed {
    didSet {
      guard topSpeed != oldValue else { return }
      motion = WorkingCogMotion(look: motionLook, speed: topSpeed)
      refresh()
    }
  }

  /// The clock kicks are read on, the working cog's (`WorkingCogLayer.clock()`).
  public static func clock() -> Double { WorkingCogLayer.clock() }

  private var stopTimer: Timer?
  private var replanTimer: Timer?
  private var lastPlan = -Double.infinity

  public override init() {
    super.init()
    setUp()
  }

  public override init(layer: Any) {
    super.init(layer: layer)
  }

  public required init?(coder: NSCoder) { nil }

  deinit {
    stopTimer?.invalidate()
    replanTimer?.invalidate()
  }

  private func setUp() {
    glyph.fillRule = .evenOdd
    rays.fillColor = nil
    rays.lineCap = .round
    cutOut.fillRule = .evenOdd
    spinner.addSublayer(glyph)
    spinner.addSublayer(rays)
    body.addSublayer(spinner)
    addSublayer(body)
    badgeLayer.contentsGravity = .resizeAspect
    addSublayer(badgeLayer)
  }

  // MARK: Motion

  /// Whether the look moves at all: nothing holds it still.
  private var canMove: Bool { !reduceMotion && !still }

  /// The look's motion, as `WorkingCogMotion` knows it: `pulse` is `working`, `tick` is `tool`.
  private var motionLook: WorkingCogLook {
    switch look.motion {
    case .pulse: .working
    case .tick: .tool
    case .still, .spin: .inactive
    }
  }

  /// Whether the four rays show: it works (pulse or tick), and nothing can move.
  public var raysShown: Bool { (look.motion == .pulse || look.motion == .tick) && !canMove }

  /// A kick at `time` on `clock()`'s clock (now by default). Ignored unless working.
  public func kick(at time: Double = RowIconLayer.clock()) {
    motion.kick(at: time)
    guard canMove else { return }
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

  /// Starts afresh as another row's icon: a reused cell calls this, not `look` and `kick`,
  /// since the layer ignores a kick older than its last one.
  public func reset(look: RowIconLook, lastKick: Double? = nil) {
    self.look = look
    motion = WorkingCogMotion(look: motionLook, speed: topSpeed)
    if let lastKick { motion.kick(at: lastKick) }
    refresh()
  }

  private func setRotation(turns: Double) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    spinner.transform = CATransform3DMakeRotation(Self.radians(turns), 0, 0, 1)
    CATransaction.commit()
  }

  private static func radians(_ turns: Double) -> CGFloat {
    CGFloat(turns * 2 * Double.pi * clockwise)
  }

  /// Brings the layers to what the look and the screen ask for.
  private func refresh() {
    let now = Self.clock()
    replanTimer?.invalidate()
    replanTimer = nil
    stopTimer?.invalidate()
    stopTimer = nil
    lastPlan = -Double.infinity
    let live = visible && canMove
    if live, motion.isMoving(now: now), let stop = motion.stopsAt {
      lastPlan = now
      spin(from: now, to: stop)
      let timer = Timer(timeInterval: max(stop - now, 0), repeats: false) { [weak self] _ in
        self?.refresh()
      }
      RunLoop.main.add(timer, forMode: .common)
      stopTimer = timer
    } else {
      spinner.removeAnimation(forKey: Self.spinKey)
      // Only a working icon keeps the angle its spin left; the others sit upright.
      let turns = canMove && (look.motion == .pulse || look.motion == .tick) ? motion.angle(now: now) : 0
      setRotation(turns: turns)
    }
    setPulse(live && motion.pulses(now: now))
    setTick(live && motion.ticks(now: now))
    setSteady(live && look.motion == .spin)
  }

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
    spinner.add(spin, forKey: Self.spinKey)
  }

  private func fadeAnimation(duration: TimeInterval) -> CABasicAnimation {
    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = 1.0
    fade.toValue = Self.lowOpacity
    fade.duration = duration
    fade.autoreverses = true
    fade.repeatCount = .infinity
    fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    fade.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 30, preferred: 20)
    fade.isRemovedOnCompletion = false
    return fade
  }

  private func setPulse(_ on: Bool) {
    if on {
      guard spinner.animation(forKey: Self.pulseKey) == nil else { return }
      spinner.add(fadeAnimation(duration: 0.9), forKey: Self.pulseKey)
    } else {
      spinner.removeAnimation(forKey: Self.pulseKey)
    }
  }

  /// A starting worker: a smooth, steady turn, one every `steadyPeriod`.
  private func setSteady(_ on: Bool) {
    if on {
      guard spinner.animation(forKey: Self.steadyKey) == nil else { return }
      let turn = CABasicAnimation(keyPath: "transform.rotation.z")
      turn.fromValue = CGFloat(0)
      turn.toValue = Self.radians(1)
      turn.duration = Self.steadyPeriod
      turn.isAdditive = true
      turn.timingFunction = CAMediaTimingFunction(name: .linear)
      turn.repeatCount = .infinity
      turn.isRemovedOnCompletion = false
      turn.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 30, preferred: 20)
      spinner.add(turn, forKey: Self.steadyKey)
    } else {
      spinner.removeAnimation(forKey: Self.steadyKey)
    }
  }

  /// A tool call: once a `tickPeriod` the icon steps 1/8 turn in `tickStep`, then holds.
  private func setTick(_ on: Bool) {
    if on {
      guard spinner.animation(forKey: Self.tickKey) == nil else { return }
      let step = Self.radians(Self.tickTurn)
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
      spinner.add(tick, forKey: Self.tickKey)
    } else {
      spinner.removeAnimation(forKey: Self.tickKey)
    }
  }

  /// Whether the animations are installed (for tests).
  var isSpinning: Bool { spinner.animation(forKey: Self.spinKey) != nil }
  var isTicking: Bool { spinner.animation(forKey: Self.tickKey) != nil }
  var isPulsing: Bool { spinner.animation(forKey: Self.pulseKey) != nil }
  var isSteady: Bool { spinner.animation(forKey: Self.steadyKey) != nil }

  // MARK: Drawing

  public override func layoutSublayers() {
    super.layoutSublayers()
    update()
  }

  private func oriented(_ path: CGPath, size: Double) -> CGPath {
    Self.flips ? RowIconGeometry.flipped(path, size: size) : path
  }

  private func oriented(_ rect: CGRect, size: Double) -> CGRect {
    Self.flips
      ? CGRect(x: rect.minX, y: size - rect.maxY, width: rect.width, height: rect.height) : rect
  }

  /// The colour a tone draws in: white while selected.
  private func ink(_ tone: StatusTone) -> CGColor {
    selected ? CGColor(gray: 1, alpha: 1) : palette.color(tone)
  }

  /// Draws `look` in the layer's bounds.
  private func update() {
    let size = Double(min(bounds.width, bounds.height))
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    guard size > 0 else { return }
    let box = CGRect(x: 0, y: 0, width: size, height: size)
    // Never `frame`: on the turned spinner it reads the rotation and wrecks the bounds.
    for layer in [body, spinner, glyph, rays] {
      layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
      layer.bounds = box
      layer.position = CGPoint(x: box.midX, y: box.midY)
    }
    let color = ink(look.tone)
    glyph.path = oriented(RowIconGeometry.glyph(for: look, size: size), size: size)
    switch look.fill {
    case .solid:
      glyph.fillColor = color
      glyph.strokeColor = nil
      glyph.lineWidth = 0
    case .outline:
      glyph.fillColor = nil
      glyph.strokeColor = color
      glyph.lineWidth = size * RowIconGeometry.strokeWidth
      glyph.lineJoin = .round
      glyph.lineCap = .round
    }
    rays.isHidden = !raysShown
    if raysShown {
      rays.path = oriented(RowIconGeometry.rays(for: look.shape, size: size), size: size)
      rays.strokeColor = color
      rays.lineWidth = size * RowIconGeometry.strokeWidth
    }
    opacity = 1
    if let badge = look.badge, badge.style != .symbol {
      updateMark(badge, size: size, box: box)
    } else if let badge = look.badge {
      cutOut.frame = box
      cutOut.path = oriented(RowIconGeometry.badgeMask(size: size), size: size)
      body.mask = cutOut
      let rect = oriented(RowIconGeometry.badgeRect(size: size), size: size)
      badgeLayer.frame = rect
      badgeLayer.contentsScale = contentsScale
      badgeLayer.contents = Self.symbolImage(
        badge.symbol, side: rect.width, scale: contentsScale, color: ink(badge.tone),
        knockout: true)
      badgeLayer.isHidden = false
    } else {
      body.mask = nil
      badgeLayer.contents = nil
      badgeLayer.isHidden = true
    }
  }

  // MARK: Disc and bare marks

  /// Draws a disc or bare badge (agent and worker states design): the badge's bitmap covers the
  /// icon's box, and `body`'s mask cuts the ring (disc) or the halo (bare) from the shape.
  private func updateMark(_ badge: RowIconLook.Badge, size: Double, box: CGRect) {
    let rect = RowIconGeometry.markRect(size: size, style: badge.style, scale: badge.scale)
    // The bitmaps are drawn y-up, so the rectangle is turned over.
    let up = CGRect(x: rect.minX, y: size - rect.maxY, width: rect.width, height: rect.height)
    let ink = self.ink(badge.tone)
    let scale = contentsScale
    // The mark grows past the box (right and below), so its bitmap covers the box and a margin.
    let margin = size * Self.markMargin
    badgeLayer.frame = box.insetBy(dx: -margin, dy: -margin)
    badgeLayer.contentsScale = scale
    badgeLayer.isHidden = false
    switch badge.style {
    case .disc:
      badgeLayer.contents = Self.bitmap(size: size, scale: scale, margin: margin) { ctx in
        ctx.setFillColor(ink)
        ctx.fillEllipse(in: up)
        Self.cutDiscSymbol(badge, in: up, scale: scale, ctx: ctx)
      }
      cutOut.frame = box
      cutOut.path = oriented(RowIconGeometry.discMask(size: size, rect: rect), size: size)
      body.mask = cutOut
    case .bare, .symbol:
      let black = CGColor(gray: 0, alpha: 1)
      let mark = Self.symbolImage(
        badge.symbol, side: rect.width, scale: scale, color: ink, heavy: true,
        knockout: badge.style == .symbol || badge.symbol.hasPrefix("exclamationmark.triangle"))
      let shape = Self.symbolImage(
        badge.symbol, side: rect.width, scale: scale, color: black, heavy: true)
      badgeLayer.contents = Self.bitmap(size: size, scale: scale, margin: margin) { ctx in
        Self.drawFit(mark, in: up, ctx: ctx)
      }
      let ring = size * RowIconGeometry.markRing
      haloMask.frame = box
      haloMask.contentsScale = scale
      haloMask.contents = Self.bitmap(size: size, scale: scale) { ctx in
        ctx.setFillColor(black)
        ctx.fill(box.insetBy(dx: -size, dy: -size))
        ctx.setBlendMode(.destinationOut)
        for step in 0..<24 {
          let angle = Double(step) * Double.pi / 12
          Self.drawFit(
            shape, in: up, dx: ring * CGFloat(cos(angle)), dy: ring * CGFloat(sin(angle)),
            ctx: ctx)
        }
      }
      body.mask = haloMask
    }
  }

  /// How far, as a share of the size, the badge's bitmap reaches past the icon's box on each side.
  static let markMargin = 0.25

  /// A bitmap of `size` points square, plus `margin` on each side, at `scale`, drawn y-up in
  /// points by `draw`, whose origin is the box's bottom left corner.
  static func bitmap(
    size: Double, scale: CGFloat, margin: Double = 0, _ draw: (CGContext) -> Void
  ) -> CGImage? {
    let full = size + 2 * margin
    let pixels = Int((full * Double(max(scale, 1))).rounded(.up))
    guard pixels > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
      let ctx = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    let k = CGFloat(pixels) / CGFloat(full)
    ctx.scaleBy(x: k, y: k)
    ctx.translateBy(x: margin, y: margin)
    draw(ctx)
    return ctx.makeImage()
  }

  /// Draws `image` aspect-fit and centred in `rect` (y-up), moved by `dx`, `dy`.
  static func drawFit(
    _ image: CGImage?, in rect: CGRect, dx: CGFloat = 0, dy: CGFloat = 0, ctx: CGContext
  ) {
    guard let image, image.width > 0, image.height > 0 else { return }
    let aspect = CGFloat(image.width) / CGFloat(image.height)
    let (w, h) = aspect >= 1 ? (rect.width, rect.width / aspect) : (rect.height * aspect, rect.height)
    ctx.draw(
      image, in: CGRect(x: rect.midX - w / 2 + dx, y: rect.midY - h / 2 + dy, width: w, height: h))
  }

  /// Cuts the disc's symbol out of the filled disc in `rect` (y-up). The shapes the font's
  /// weights can't make bold enough are drawn: pause, stop, clock and exclamationmark; a dollar
  /// sign is the font's with a thicker centre stroke; any other symbol is the font's.
  private static func cutDiscSymbol(
    _ badge: RowIconLook.Badge, in rect: CGRect, scale: CGFloat, ctx: CGContext
  ) {
    let r = rect.width / 2 * badge.scale / RowIconGeometry.discScale
    let c = CGPoint(x: rect.midX, y: rect.midY)
    ctx.saveGState()
    defer { ctx.restoreGState() }
    ctx.setBlendMode(.clear)
    ctx.setLineCap(.round)
    ctx.setStrokeColor(CGColor(gray: 0, alpha: 1))
    ctx.setFillColor(CGColor(gray: 0, alpha: 1))
    switch badge.symbol {
    case "clock":
      ctx.setLineWidth(r * 0.2)
      ctx.move(to: CGPoint(x: c.x, y: c.y + r * 0.72))
      ctx.addLine(to: c)
      ctx.addLine(to: CGPoint(x: c.x + r * 0.55, y: c.y))
      ctx.strokePath()
    case "exclamationmark":
      ctx.setLineWidth(r * 0.3)
      ctx.move(to: CGPoint(x: c.x, y: c.y + r * 0.45))
      ctx.addLine(to: CGPoint(x: c.x, y: c.y - r * 0.08))
      ctx.strokePath()
      let d = r * 0.17
      ctx.fillEllipse(in: CGRect(x: c.x - d, y: c.y - r * 0.48 - d, width: 2 * d, height: 2 * d))
    case "pause":
      let w = r * 0.26
      let h = r * 0.9
      let gap = r * 0.22
      for x in [c.x - gap / 2 - w, c.x + gap / 2] {
        ctx.addPath(
          CGPath(
            roundedRect: CGRect(x: x, y: c.y - h / 2, width: w, height: h),
            cornerWidth: w * 0.3, cornerHeight: w * 0.3, transform: nil))
      }
      ctx.fillPath()
    case "stop":
      let s = r * 0.8
      ctx.addPath(
        CGPath(
          roundedRect: CGRect(x: c.x - s / 2, y: c.y - s / 2, width: s, height: s),
          cornerWidth: s * 0.15, cornerHeight: s * 0.15, transform: nil))
      ctx.fillPath()
    default:
      let image = symbolImage(
        badge.symbol, side: rect.width, scale: scale, color: CGColor(gray: 0, alpha: 1),
        heavy: true)
      let s = r * 1.16
      ctx.setBlendMode(.destinationOut)
      drawFit(image, in: CGRect(x: c.x - s / 2, y: c.y - s / 2, width: s, height: s), ctx: ctx)
      if badge.symbol == "dollarsign" {
        ctx.setBlendMode(.clear)
        ctx.setLineWidth(r * 0.16)
        ctx.move(to: CGPoint(x: c.x, y: c.y + r * 0.5))
        ctx.addLine(to: CGPoint(x: c.x, y: c.y - r * 0.5))
        ctx.strokePath()
      }
    }
  }

  /// `image` with its opaque pixels painted `color` (`sourceAtop`: holes stay holes).
  static func tinted(_ image: CGImage, color: CGColor) -> CGImage? {
    guard
      let ctx = CGContext(
        data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    ctx.draw(image, in: rect)
    ctx.setBlendMode(.sourceAtop)
    ctx.setFillColor(color)
    ctx.fill(rect)
    return ctx.makeImage()
  }

  /// An SF Symbol drawn in `color` at `side` points, as a bitmap for a layer's contents; `heavy`
  /// is the heaviest weight (the disc and bare marks), else bold. `knockout` (macOS) draws the
  /// symbol as one template shape, so a glyph inside another (the shield's `!`) is a hole, then
  /// tints it: a palette of one colour would paint the `!` the shield's colour and hide it.
  static func symbolImage(
    _ name: String, side: CGFloat, scale: CGFloat, color: CGColor, heavy: Bool = false,
    knockout: Bool = false
  ) -> CGImage? {
    #if os(macOS)
      // Drawn in pixels, so the bitmap is sharp at the layer's `contentsScale`.
      let pixels = side * max(scale, 1)
      var config = NSImage.SymbolConfiguration(pointSize: pixels, weight: heavy ? .heavy : .bold)
      if !knockout {
        config = config.applying(
          NSImage.SymbolConfiguration(paletteColors: [NSColor(cgColor: color) ?? .gray]))
      }
      guard
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
          .withSymbolConfiguration(config)
      else { return nil }
      var rect = CGRect(x: 0, y: 0, width: pixels, height: pixels)
      guard let drawn = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
        return nil
      }
      return knockout ? tinted(drawn, color: color) : drawn
    #else
      let config = UIImage.SymbolConfiguration(pointSize: side, weight: heavy ? .heavy : .bold)
      guard
        let image = UIImage(systemName: name, withConfiguration: config)?
          .withTintColor(UIColor(cgColor: color), renderingMode: .alwaysOriginal)
      else { return nil }
      let format = UIGraphicsImageRendererFormat()
      format.scale = scale
      let box = CGSize(width: side, height: side)
      return UIGraphicsImageRenderer(size: box, format: format).image { _ in
        let fit = min(side / max(image.size.width, 1), side / max(image.size.height, 1))
        let drawn = CGSize(width: image.size.width * fit, height: image.size.height * fit)
        image.draw(
          in: CGRect(
            x: (side - drawn.width) / 2, y: (side - drawn.height) / 2, width: drawn.width,
            height: drawn.height))
      }.cgImage
    #endif
  }
}
