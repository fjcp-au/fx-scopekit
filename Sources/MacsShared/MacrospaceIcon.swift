import CoreGraphics
import Foundation

#if os(macOS)
  import AppKit
  public typealias MacrospaceImage = NSImage
#else
  import UIKit
  public typealias MacrospaceImage = UIImage
#endif

/// The macrospace's icon (chunkier icons design, 30 Nov 2026): three stacked cubes, drawn in
/// code because SF Symbols has no such stack. The box is 16 units, y down, scaled to the size.
public enum MacrospaceIcon {
  public enum Style: Sendable {
    /// Solid cubes with even gaps between them: the tree's root, in the folders' blue.
    case fill
    /// The same cubes stroked 1/16 of the size: headings and the sidebar's root.
    case outline
  }

  /// One cube, by the centre of its top face, in the 16-unit box.
  struct Cube: Equatable {
    static let halfWidth = 3.75
    static let topHalfHeight = 2.0625
    static let side = 3.675

    var cx: Double
    var cy: Double

    /// The six corners of the outline, from the top, clockwise.
    var outline: [CGPoint] {
      let (a, t, e) = (Self.halfWidth, Self.topHalfHeight, Self.side)
      return [
        CGPoint(x: cx, y: cy - t), CGPoint(x: cx + a, y: cy), CGPoint(x: cx + a, y: cy + e),
        CGPoint(x: cx, y: cy + t + e), CGPoint(x: cx - a, y: cy + e), CGPoint(x: cx - a, y: cy),
      ]
    }

    /// The face lines: the top face's lower edges, and the front edge.
    var faceLines: [[CGPoint]] {
      let (a, t, e) = (Self.halfWidth, Self.topHalfHeight, Self.side)
      return [
        [CGPoint(x: cx - a, y: cy), CGPoint(x: cx, y: cy + t), CGPoint(x: cx + a, y: cy)],
        [CGPoint(x: cx, y: cy + t), CGPoint(x: cx, y: cy + t + e)],
      ]
    }
  }

  /// The cubes, back to front.
  static let cubes = [
    Cube(cx: 8, cy: 4.325), Cube(cx: 4.25, cy: 10.0625), Cube(cx: 11.75, cy: 10.0625),
  ]

  /// How far a cut that ends in the open runs on past the outline, in box units.
  static let runOn = 0.6

  /// The cuts that belong to no one cube: the front cubes' common edge and the valley between
  /// them and the back cube, each open end run on past the outline.
  static var sharedCuts: CGPath {
    let path = CGMutablePath()
    let front = cubes[1]
    let (a, t, e) = (Cube.halfWidth, Cube.topHalfHeight, Cube.side)
    let meet = CGPoint(x: front.cx + a, y: front.cy)
    path.move(to: meet)
    path.addLine(to: CGPoint(x: meet.x, y: meet.y + e + runOn))
    // The valley: from each front cube's top vertex down to the meeting point, run on up and out.
    let left = CGPoint(x: front.cx, y: front.cy - t)
    let right = CGPoint(x: cubes[2].cx, y: cubes[2].cy - t)
    func extended(_ end: CGPoint) -> CGPoint {
      let (dx, dy) = (end.x - meet.x, end.y - meet.y)
      let length = (dx * dx + dy * dy).squareRoot()
      return CGPoint(x: end.x + dx / length * runOn, y: end.y + dy / length * runOn)
    }
    path.move(to: extended(left))
    path.addLine(to: meet)
    path.addLine(to: extended(right))
    return path
  }

  /// The gap round a front cube, the clearing of the face lines and the softening of the
  /// filled corners, in box units.
  static let gap = 0.8
  static let soften = 0.5
  static let outlineWidth = 1.0

  /// Draws the icon into `context` in black, whose y axis points down and whose unit is one
  /// point of a 16-point box (the caller scales and flips it).
  static func draw(in context: CGContext, style: Style) {
    func polygon(_ points: [CGPoint]) -> CGPath {
      let path = CGMutablePath()
      path.addLines(between: points)
      path.closeSubpath()
      return path
    }
    func lines(_ cube: Cube) -> CGPath {
      let path = CGMutablePath()
      for line in cube.faceLines { path.addLines(between: line) }
      return path
    }
    context.setFillColor(CGColor(gray: 0, alpha: 1))
    context.setStrokeColor(CGColor(gray: 0, alpha: 1))
    context.setLineJoin(.round)
    context.setLineCap(.round)
    switch style {
    case .outline:
      context.setLineWidth(outlineWidth)
      for cube in cubes {
        context.addPath(polygon(cube.outline))
        context.addPath(lines(cube))
        context.strokePath()
      }
    case .fill:
      // Fill every outline (stroked a little, to soften the corners), then clear the gaps
      // centred on each edge, so each neighbour loses half the gap.
      context.setLineWidth(soften)
      for cube in cubes {
        context.addPath(polygon(cube.outline))
        context.drawPath(using: .fillStroke)
      }
      let cuts = CGMutablePath()
      for cube in cubes { cuts.addPath(lines(cube)) }
      cuts.addPath(sharedCuts)
      context.setBlendMode(.clear)
      context.setLineWidth(gap)
      context.setLineCap(.butt)
      context.addPath(cuts)
      context.strokePath()
      context.setBlendMode(.normal)
    }
  }

  /// Pixels per point of the bitmap, so the icon is sharp at any backing scale.
  static let bitmapScale = 4

  /// The icon drawn into a bitmap `pointSize` points square, as a `CGImage` in black on
  /// clear. Nil for a size that is not positive.
  static func bitmap(pointSize: CGFloat, style: Style) -> CGImage? {
    guard pointSize > 0 else { return nil }
    let pixels = max(Int((pointSize * CGFloat(bitmapScale)).rounded()), 1)
    guard
      let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    // Bitmap contexts have the origin at the bottom left: flip to y down, then scale the
    // 16-unit box to the pixels.
    context.translateBy(x: 0, y: CGFloat(pixels))
    context.scaleBy(x: 1, y: -1)
    let scale = CGFloat(pixels) / 16
    context.scaleBy(x: scale, y: scale)
    draw(in: context, style: style)
    return context.makeImage()
  }

  /// The icon as a template image `pointSize` points square, so tinting and a selected row's
  /// white work as for a symbol.
  public static func image(pointSize: CGFloat, style: Style) -> MacrospaceImage {
    let cgImage = bitmap(pointSize: pointSize, style: style)
    #if os(macOS)
      let size = NSSize(width: max(pointSize, 0), height: max(pointSize, 0))
      let image = cgImage.map { NSImage(cgImage: $0, size: size) } ?? NSImage(size: size)
      image.isTemplate = true
      return image
    #else
      guard let cgImage else { return UIImage() }
      return UIImage(cgImage: cgImage, scale: CGFloat(bitmapScale), orientation: .up)
        .withRenderingMode(.alwaysTemplate)
    #endif
  }
}
