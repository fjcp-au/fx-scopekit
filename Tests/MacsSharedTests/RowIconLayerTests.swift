import CoreGraphics
import Foundation
import MacsSharedCore
import QuartzCore
import Testing

@testable import MacsShared

@MainActor
struct RowIconLayerTests {
  private func layer(_ look: RowIconLook, size: CGFloat = 16) -> RowIconLayer {
    let layer = RowIconLayer()
    layer.bounds = CGRect(x: 0, y: 0, width: size, height: size)
    layer.contentsScale = 2
    layer.look = look
    layer.layoutIfNeeded()
    return layer
  }

  private let size = 100.0

  @Test func theSparkleReachesTheBoxEdgesAndHasASolidCentre() {
    let path = RowIconGeometry.sparkle(size: size)
    let box = path.boundingBoxOfPath
    #expect(abs(box.minX) < 0.5 && abs(box.minY) < 0.5)
    #expect(abs(box.maxX - size) < 0.5 && abs(box.maxY - size) < 0.5)
    #expect(path.contains(CGPoint(x: 50, y: 50), using: .evenOdd))
    // Concave: the middle of a diagonal side is far inside the box's corner.
    #expect(!path.contains(CGPoint(x: 75, y: 25), using: .evenOdd))
    #expect(path.contains(CGPoint(x: 50, y: 5), using: .evenOdd))
  }

  @Test func theCogIsAPlainGearWithARoundHoleAndAllItsTeeth() {
    let cog = RowIconGeometry.cog(size: size)
    #expect(!cog.contains(CGPoint(x: 50, y: 50), using: .evenOdd))
    // Round hub: a corner of the square a square hub would cut is still metal.
    #expect(cog.contains(CGPoint(x: 50 + 18, y: 50 + 18), using: .evenOdd))
    for tip in [CGPoint(x: 50, y: 2), CGPoint(x: 50, y: 98), CGPoint(x: 98, y: 50), CGPoint(x: 2, y: 50)] {
      #expect(cog.contains(tip, using: .evenOdd), "\(tip)")
    }
  }

  @Test func theBadgeSitsAtTheBottomRightAndIsHalfTheWidth() {
    let rect = RowIconGeometry.badgeRect(size: size)
    #expect(rect == CGRect(x: 50, y: 50, width: 50, height: 50))
    let mask = RowIconGeometry.badgeMask(size: size)
    // Inside the ring is cut out (even-odd), outside it is kept.
    #expect(!mask.contains(CGPoint(x: 75, y: 75), using: .evenOdd))
    #expect(mask.contains(CGPoint(x: 10, y: 10), using: .evenOdd))
  }

  @Test func aSolidLookFillsAndAnOutlineStrokes() {
    let solid = layer(RowIconLook(shape: .sparkle, tone: .working))
    #expect(solid.glyph.fillColor != nil)
    #expect(solid.glyph.strokeColor == nil)
    let outline = layer(RowIconLook(shape: .sparkle, tone: .dormant, fill: .outline))
    #expect(outline.glyph.fillColor == nil)
    #expect(outline.glyph.strokeColor != nil)
    #expect(abs(outline.glyph.lineWidth - 1) < 0.001)  // 1/16 of 16 pt
  }

  /// The share of the box a path covers, by sampling a grid of points.
  private func coverage(_ path: CGPath) -> Double {
    let n = 100
    var hits = 0
    for x in 0..<n {
      for y in 0..<n {
        let p = CGPoint(x: (Double(x) + 0.5) * size / Double(n), y: (Double(y) + 0.5) * size / Double(n))
        if path.contains(p, using: .evenOdd) { hits += 1 }
      }
    }
    return Double(hits) / Double(n * n)
  }

  @Test func theChunkySparkleCoversAboutAThirdOfTheBoxAndTheCogLess() {
    let sparkle = coverage(RowIconGeometry.sparkle(size: size))
    #expect(abs(sparkle - 0.34) < 0.03, "\(sparkle)")
    let cog = coverage(RowIconGeometry.cog(size: size))
    #expect(abs(cog - 0.45) < 0.03, "\(cog)")
  }

  @Test func theSparkleWaistIsHalfTheRadiusAndItsTipsAreRounded() {
    let path = RowIconGeometry.sparkle(size: size)
    // A side's midpoint is 0.5 r from the centre, on the diagonal.
    let d = 25 / 2.0.squareRoot()
    #expect(path.contains(CGPoint(x: 50 + d - 1, y: 50 - d + 1), using: .evenOdd))
    #expect(!path.contains(CGPoint(x: 50 + d + 1.5, y: 50 - d - 1.5), using: .evenOdd))
    // The tip is round: its corner, 0.1 r either side of the axis, is cut off.
    #expect(!path.contains(CGPoint(x: 50 + 4.9, y: 0.3), using: .evenOdd))
    #expect(path.contains(CGPoint(x: 50, y: 0.6), using: .evenOdd))
  }

  @Test func theRaysOfBothShapesStayInsideTheBox() {
    for shape in [RowIconLook.Shape.sparkle, .cog] {
      let box = RowIconGeometry.rays(for: shape, size: size).boundingBoxOfPath
      #expect(box.minX >= 0 && box.minY >= 0 && box.maxX <= size && box.maxY <= size)
    }
    // The sparkle's rays run from 0.70 r to 1.05 r.
    let box = RowIconGeometry.rays(for: .sparkle, size: size).boundingBoxOfPath
    #expect(abs(box.maxX - (50 + 50 * 1.05 * 2.0.squareRoot() / 2)) < 0.01)
    #expect(abs(box.minX - (50 - 50 * 1.05 * 2.0.squareRoot() / 2)) < 0.01)
  }

  @Test func theIdleBlueIsOpaqueAndPaleWithWhite() throws {
    let idle = RowIconPalette.current().color(.idle)
    #expect(idle.alpha == 1)
    let c = try #require(idle.components)
    // systemBlue mixed 0.4 with white in sRGB: red is about 0.4 (systemBlue's red is near 0),
    // so a Generic RGB or perceptual mix fails; and it is still blue.
    #expect(c[0] >= 0.38 && c[0] <= 0.42 && c[1] >= 0.39 && c[2] > c[0] && c[2] > 0.9)
  }

  @Test func theWorkingCogIsTheRowIconsCogCentredInItsRect() {
    let rect = CGRect(x: 3, y: 5, width: 20, height: 30)
    let path = WorkingCogLayer.cogPath(in: rect, teeth: WorkingCogLayer.teeth)
    let box = path.boundingBoxOfPath
    #expect(abs(box.midX - rect.midX) < 0.01 && abs(box.midY - rect.midY) < 0.01)
    #expect(abs(box.width - 20) < 0.2)  // a tooth's flat top is a little inside the radius
    let hole = CGPoint(x: rect.midX + 20 / 2 * 0.35, y: rect.midY)
    #expect(!path.contains(hole, using: .evenOdd))  // inside the 0.4 hole, outside today's 0.3
  }

  @Test func theBadgeShowsWithItsMaskAndOnlyWhenTheLookHasOne() {
    let plain = layer(RowIconLook(shape: .sparkle, tone: .idle))
    #expect(plain.badgeLayer.isHidden)
    #expect(plain.body.mask == nil)
    let badged = layer(
      RowIconLook(
        shape: .sparkle, tone: .attention,
        badge: .init(symbol: "questionmark.circle.fill", tone: .attention)))
    #expect(!badged.badgeLayer.isHidden)
    #expect(badged.body.mask != nil)
    #expect(badged.badgeLayer.contents != nil)
  }

  private func srgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat) -> CGColor {
    CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [r, g, b, a])!
  }

  @Test func aSeeThroughColourIsFlattenedOverTheBackground() throws {
    let flat = RowIconPalette.flatten(
      srgb(0.5, 0.5, 0.5, 0.5), over: srgb(0.2, 0.2, 0.2, 1))
    let c = try #require(flat.components)
    #expect(c.count == 4 && c[3] == 1)
    #expect(abs(c[0] - 0.35) < 0.001 && abs(c[1] - 0.35) < 0.001 && abs(c[2] - 0.35) < 0.001)
  }

  @Test func anOpaqueColourOrNoBackgroundPassesThrough() {
    let opaque = srgb(0.1, 0.2, 0.3, 1)
    #expect(RowIconPalette.flatten(opaque, over: srgb(1, 1, 1, 1)) == opaque)
    let seeThrough = srgb(0.1, 0.2, 0.3, 0.5)
    #expect(RowIconPalette.flatten(seeThrough, over: nil) == seeThrough)
  }

  @Test func everyFormerGreyToneIsTheOpaqueIdleBlueOverAnyRow() {
    for gray: CGFloat in [1, 0.1] {
      let palette = RowIconPalette.current(
        over: RowIconColor(red: gray, green: gray, blue: gray, alpha: 1))
      for tone in [StatusTone.ended, .dormant, .paused] {
        #expect(palette.color(tone) == palette.color(.idle))
        #expect(palette.color(tone).alpha == 1)
      }
    }
  }

  #if os(macOS)
    /// The alpha of each pixel down the middle column of `image`.
    private func centreColumnAlpha(_ image: CGImage) -> [UInt8] {
      let ctx = CGContext(
        data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
      let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
      return (0..<image.height).map { data[$0 * ctx.bytesPerRow + (image.width / 2) * 4 + 3] }
    }

    @Test func theShieldsExclamationMarkIsAHoleNotTheShieldsColour() throws {
      let white = srgb(1, 1, 1, 1)
      let image = try #require(
        RowIconLayer.symbolImage(
          "exclamationmark.shield.fill", side: 60, scale: 2, color: white, heavy: true,
          knockout: true))
      let alpha = centreColumnAlpha(image)
      let first = try #require(alpha.firstIndex { $0 > 200 })
      let last = try #require(alpha.lastIndex { $0 > 200 })
      #expect(alpha[first...last].contains { $0 < 30 }, "the ! should show through the shield")

      // The bug: one palette colour paints the ! like the shield, so the column has no gap.
      let painted = try #require(
        RowIconLayer.symbolImage(
          "exclamationmark.shield.fill", side: 60, scale: 2, color: white, heavy: true,
          knockout: false))
      let flat = centreColumnAlpha(painted)
      let top = try #require(flat.firstIndex { $0 > 200 })
      let bottom = try #require(flat.lastIndex { $0 > 200 })
      #expect(!flat[top...bottom].contains { $0 < 30 }, "without knockout the ! is the shield's colour")
    }

    @Test func theTrianglesExclamationMarkIsAHole() throws {
      let image = try #require(
        RowIconLayer.symbolImage(
          "exclamationmark.triangle.fill", side: 60, scale: 2, color: srgb(1, 1, 0, 1),
          heavy: true, knockout: true))
      let alpha = centreColumnAlpha(image)
      let first = try #require(alpha.firstIndex { $0 > 200 })
      let last = try #require(alpha.lastIndex { $0 > 200 })
      #expect(alpha[first...last].contains { $0 < 30 }, "the ! should show through the triangle")
    }

    @Test func aSymbolBadgeOnALayerHasItsExclamationMarkAsAHole() throws {
      let drawn = layer(
        RowIconLook(
          shape: .sparkle, tone: .idle,
          badge: RowIconLook.Badge(symbol: "exclamationmark.shield.fill", tone: .caution)),
        size: 60)
      let contents = try #require(drawn.badgeLayer.contents)
      let image = contents as! CGImage
      let alpha = centreColumnAlpha(image)
      let first = try #require(alpha.firstIndex { $0 > 200 })
      let last = try #require(alpha.lastIndex { $0 > 200 })
      #expect(alpha[first...last].contains { $0 < 30 }, "the ! should show through the badge")
    }

    @Test func theCautionToneIsOpaqueYellowOverAnyRow() {
      let plain = RowIconPalette.current().color(.caution)
      let striped = RowIconPalette.current(over: RowIconColor(red: 0.9, green: 0.9, blue: 0.9, alpha: 1))
        .color(.caution)
      #expect(plain.alpha == 1 && plain == striped)
    }
  #endif

  @Test func theMarkBoxOfADiscAndOfABareMark() {
    let base = 100 * RowIconGeometry.markShare
    let disc = RowIconGeometry.markRect(size: 100, style: .disc, scale: 1.3)
    #expect(abs(disc.width - base * RowIconGeometry.discScale) < 0.001)
    #expect(abs(disc.midX - (100 - base / 2)) < 0.001)
    #expect(abs(disc.midY - (100 - base / 2)) < 0.001)
    let bare = RowIconGeometry.markRect(size: 100, style: .bare, scale: 1.3)
    #expect(abs(bare.width - base * 1.3) < 0.001)
    #expect(abs(bare.midX - (100 - base / 2)) < 0.001)
    // Both reach past the box's right and bottom edges, which the badge bitmap allows for.
    #expect(bare.maxX > 100 && disc.maxX > 100)
  }

  @Test func aDiscAndABareMarkDrawWithAMaskAndGoWithTheBadge() {
    for badge in [RowIconLook.Badge.disc("stop", .idle, scale: 1.3), .bare("lock.fill", .ended)] {
      let drawn = layer(RowIconLook(shape: .sparkle, tone: .idle, badge: badge))
      #expect(!drawn.badgeLayer.isHidden)
      #expect(drawn.badgeLayer.contents != nil)
      #expect(drawn.body.mask != nil)
      // The bitmap covers the box and a margin, so the mark isn't clipped at the box.
      #expect(drawn.badgeLayer.frame.width > 16 && drawn.badgeLayer.frame.maxX > 16)
      drawn.look = RowIconLook(shape: .sparkle, tone: .idle)
      drawn.layoutIfNeeded()
      #expect(drawn.badgeLayer.isHidden)
      #expect(drawn.badgeLayer.contents == nil)
      #expect(drawn.body.mask == nil)
    }
  }

  @Test func everyAgentAndWorkerStateDrawsWithoutAMissingSymbol() {
    let looks = AgentStatus.allCases.map { ("\($0)", $0.look()) }
      + WorkerStatus.allCases.map { ("\($0)", $0.look) }
    for (name, look) in looks {
      let drawn = layer(look)
      #expect(drawn.glyph.path != nil, "\(name)")
      #expect(drawn.opacity == 1, "\(name)")
      if look.badge != nil { #expect(drawn.badgeLayer.contents != nil, "\(name)") }
    }
  }

  @Test func theFoldersBlueIsOneNamedColour() {
    #expect(RowIconPalette.folderBlue.cgColor.numberOfComponents >= 3)
  }

  // MARK: Motion

  private func live(_ look: RowIconLook, visible: Bool = true) -> RowIconLayer {
    let icon = layer(look)
    icon.visible = visible
    return icon
  }

  private var runningWorker: RowIconLook { WorkerStatus.running.look }
  private var idleShell: RowIconLook { WorkerStatus.idle.look }
  private var toolLook: RowIconLook {
    var look = WorkerStatus.running.look
    look.motion = .tick
    return look
  }
  /// The steady turn is still in the layer, though no state uses it now.
  private var startingLook: RowIconLook {
    RowIconLook(shape: .cog, tone: .idle, motion: .spin)
  }

  @Test func aStartingOrShuttingDownIconPulsesAndItsDiscStaysStill() {
    let starting = live(WorkerStatus.starting.look)
    #expect(starting.isPulsing && !starting.isSteady)
    let exiting = live(AgentStatus.exiting.look())
    #expect(exiting.isPulsing)
    #expect(exiting.badgeLayer.animationKeys() == nil, "a disc never moves")
    #expect(exiting.badgeLayer.superlayer !== exiting.spinner)
  }

  @Test func aWorkingIconPulsesAndAKickSpinsIt() {
    let icon = live(runningWorker)
    #expect(icon.isPulsing && !icon.isSpinning)
    icon.kick()
    #expect(icon.isSpinning && !icon.isPulsing)
  }

  @Test func aToolIconTicksUntilAKick() {
    let icon = live(toolLook)
    #expect(icon.isTicking && !icon.isPulsing)
    icon.kick()
    #expect(icon.isSpinning && !icon.isTicking)
  }

  @Test func aStartingWorkerTurnsSteadilyAndDoesNotPulseOrTick() throws {
    let icon = live(startingLook)
    #expect(icon.isSteady && !icon.isPulsing && !icon.isTicking)
    icon.kick()
    #expect(icon.isSteady && !icon.isSpinning)
    let turn = try #require(icon.spinner.animation(forKey: RowIconLayer.steadyKey) as? CABasicAnimation)
    #expect(turn.duration == RowIconLayer.steadyPeriod && !turn.autoreverses)
    #expect(turn.repeatCount == .infinity && turn.isAdditive)
  }

  @Test func aStillOrOffScreenIconNeverMoves() {
    let off = live(runningWorker, visible: false)
    off.kick()
    #expect(!off.isPulsing && !off.isSpinning)
    #expect(!live(startingLook, visible: false).isSteady)
    let idle = live(idleShell)
    idle.kick()
    #expect(!idle.isPulsing && !idle.isSpinning && !idle.isTicking && !idle.isSteady)
  }

  @Test func underReduceMotionOrStillNothingMovesAndAWorkingIconShowsRays() {
    for hold in [\RowIconLayer.reduceMotion, \RowIconLayer.still] {
      let icon = live(runningWorker)
      icon[keyPath: hold] = true
      icon.kick()
      #expect(!icon.isPulsing && !icon.isSpinning && !icon.isTicking)
      #expect(icon.raysShown && !icon.rays.isHidden)
      let starting = live(startingLook)
      starting[keyPath: hold] = true
      #expect(!starting.isSteady)
      #expect(!starting.raysShown)
    }
    #expect(!live(runningWorker).raysShown)
  }

  @Test func aSelectedIconDrawsWhite() {
    let icon = live(runningWorker)
    icon.selected = true
    #expect(icon.glyph.fillColor == CGColor(gray: 1, alpha: 1))
    icon.selected = false
    #expect(icon.glyph.fillColor != CGColor(gray: 1, alpha: 1))
  }

  @Test func theRaysLieOutsideTheShapeForBothShapes() {
    for shape in [RowIconLook.Shape.sparkle, .cog] {
      let rays = RowIconGeometry.rays(for: shape, size: 100)
      #expect(!rays.isEmpty)
      let box = rays.boundingBoxOfPath
      #expect(box.minX >= -1 && box.maxX <= 101)
      let shape = RowIconGeometry.glyph(for: RowIconLook(shape: shape, tone: .working), size: 100)
      // Each ray is a line: its far end lies outside the shape.
      var ends: [CGPoint] = []
      rays.applyWithBlock { element in
        let e = element.pointee
        if e.type == .addLineToPoint { ends.append(e.points[0]) }
      }
      #expect(!ends.isEmpty)
      for end in ends { #expect(!shape.contains(end, using: .evenOdd)) }
    }
  }

  /// Item 020919: a redraw while the spinner is turned must not move its pivot.
  @Test func aRedrawWhileTurnedKeepsThePivotAtTheCentre() {
    let icon = live(runningWorker)
    icon.kick()
    #expect(!CATransform3DIsIdentity(icon.spinner.transform))
    let box = icon.spinner.bounds
    icon.spinner.transform = CATransform3DMakeRotation(.pi / 4, 0, 0, 1)
    let rotation = icon.spinner.transform
    // The view sets the scale on every layout; that redraws the layers while turned.
    icon.contentsScale = 3
    icon.contentsScale = 2
    for layer in [icon.spinner, icon.glyph, icon.rays] {
      #expect(layer.bounds == box)
      #expect(layer.position == CGPoint(x: box.midX, y: box.midY))
      #expect(layer.anchorPoint == CGPoint(x: 0.5, y: 0.5))
    }
    #expect(CATransform3DEqualToTransform(icon.spinner.transform, rotation))
  }

  @Test func anIconThatStopsWorkingSitsUpright() {
    let icon = live(runningWorker)
    icon.kick()
    icon.look = WorkerStatus.failed.look
    #expect(CATransform3DIsIdentity(icon.spinner.transform))
  }
}
