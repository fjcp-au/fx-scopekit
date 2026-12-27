import CoreGraphics
import Foundation
import MacsSharedCore

/// The row icon's shapes (row icons design, 30 Nov 2026, "Drawing"), as paths in a square of
/// `size`, origin at the top left, y down. `RowIconLayer` flips them for a Mac layer.
enum RowIconGeometry {
  /// The outline's stroke, as a part of the size.
  static let strokeWidth = 1.0 / 16
  /// The badge's width, as a part of the size.
  static let badgeWidth = 0.5
  /// The ring cut out around the badge, as a part of the size.
  static let badgeRing = 0.07
  /// The box of a disc or bare mark, as a part of the size (agent and worker states design).
  static let markShare = 0.55
  /// Every disc is this much bigger than the box; a mark's own scale sizes its content.
  static let discScale = 1.2
  /// The ring cut around a disc, and the halo around a bare mark, as a part of the size.
  static let markRing = 0.08
  static let teeth = 8
  /// The cog's hole, as a part of its radius.
  static let cogHole = 0.4

  /// The sparkle's waist (the distance from the centre to a side's midpoint) and the radius of
  /// each rounded tip, as parts of the radius (chunkier icons design, 30 Nov 2026).
  static let sparkleWaist = 0.50
  static let sparkleTip = 0.10

  /// A four-point sparkle reaching the box's edges: each tip a half circle, each side one cubic
  /// whose midpoint is `sparkleWaist` from the centre. About 0.34 of the box is ink.
  static func sparkle(size: Double) -> CGPath {
    let r = size / 2
    let tip = sparkleTip
    let arm = (4 - 8 * sparkleWaist / 2.0.squareRoot()) / 3
    let axes: [(Double, Double)] = [(0, 1), (1, 0), (0, -1), (-1, 0)]
    func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: r + r * x, y: r + r * y) }
    let path = CGMutablePath()
    for i in 0..<4 {
      let (ax, ay) = axes[i]
      let (nx, ny) = axes[(i + 1) % 4]
      let s0 = (ax * (1 - tip) + nx * tip, ay * (1 - tip) + ny * tip)
      let s1 = (nx * (1 - tip) + ax * tip, ny * (1 - tip) + ay * tip)
      if i == 0 { path.move(to: pt(s0.0, s0.1)) }
      path.addCurve(
        to: pt(s1.0, s1.1),
        control1: pt(s0.0 - ax * arm, s0.1 - ay * arm),
        control2: pt(s1.0 - nx * arm, s1.1 - ny * arm))
      let start = atan2(ay, ax)
      path.addArc(
        center: pt(nx * (1 - tip), ny * (1 - tip)), radius: r * tip,
        startAngle: start, endAngle: start - .pi, clockwise: true)
    }
    path.closeSubpath()
    return path
  }

  /// A gear (`WorkingCogLayer`'s: root 0.74 r, hole 0.4 r), to fill with the even-odd rule,
  /// or to stroke. A state is told by its tone, badge and motion, never by the gear's shape.
  static func cog(size: Double) -> CGPath {
    let outer = size / 2
    let center = CGPoint(x: outer, y: outer)
    let root = outer * 0.74
    let hole = outer * cogHole
    let path = CGMutablePath()
    let step = 2 * Double.pi / Double(teeth)
    var first = true
    for tooth in 0..<teeth {
      let base = Double(tooth) * step
      let corners = [
        (base - step * 0.30, root), (base - step * 0.16, outer),
        (base + step * 0.16, outer), (base + step * 0.30, root),
      ]
      for corner in corners {
        let point = CGPoint(
          x: center.x + corner.1 * cos(corner.0), y: center.y + corner.1 * sin(corner.0))
        if first { path.move(to: point) } else { path.addLine(to: point) }
        first = false
      }
    }
    path.closeSubpath()
    let hub = CGRect(x: center.x - hole, y: center.y - hole, width: hole * 2, height: hole * 2)
    path.addEllipse(in: hub)
    return path
  }

  static func glyph(for look: RowIconLook, size: Double) -> CGPath {
    switch look.shape {
    case .sparkle: sparkle(size: size)
    case .cog: cog(size: size)
    }
  }

  /// Four short rays, drawn when nothing moves (Reduce Motion, or `still`) so a working icon
  /// never rests on colour alone: a sparkle's lie at the diagonals, in its notches; a cog's
  /// lie between its teeth, beyond the root.
  static func rays(for shape: RowIconLook.Shape, size: Double) -> CGPath {
    let r = size / 2
    let (from, to, offset): (Double, Double, Double) =
      shape == .sparkle ? (0.70, 1.05, 0) : (0.8, 1.0, Double.pi / 8)
    let path = CGMutablePath()
    for index in 0..<4 {
      let angle = Double.pi / 4 + Double(index) * Double.pi / 2 + offset
      path.move(to: CGPoint(x: r + r * from * cos(angle), y: r + r * from * sin(angle)))
      path.addLine(to: CGPoint(x: r + r * to * cos(angle), y: r + r * to * sin(angle)))
    }
    return path
  }

  /// The badge's square: about half the icon's width, in the bottom-right corner.
  static func badgeRect(size: Double) -> CGRect {
    let side = size * badgeWidth
    return CGRect(x: size - side, y: size - side, width: side, height: side)
  }

  /// What is cut from the glyph around the badge: the whole box, less a ring wider than the
  /// badge. A mask, not paint, so it works on any background.
  static func badgeMask(size: Double) -> CGPath {
    ringMask(size: size, around: badgeRect(size: size), ring: size * badgeRing)
  }

  /// The box of a disc or bare mark, in the icon's top-left coordinates: the usual box sits in
  /// the bottom-right corner, a bigger one grows from its centre. A disc is `discScale` of the
  /// box; a bare mark is its own `scale` of it.
  static func markRect(size: Double, style: RowIconLook.Badge.Style, scale: Double) -> CGRect {
    let base = size * markShare
    let side = base * (style == .disc ? discScale : scale)
    let grow = (side - base) / 2
    return CGRect(x: size - base - grow, y: size - base - grow, width: side, height: side)
  }

  /// What is cut from the glyph around a disc: the whole box, less a ring round `rect`.
  static func discMask(size: Double, rect: CGRect) -> CGPath {
    ringMask(size: size, around: rect, ring: size * markRing)
  }

  private static func ringMask(size: Double, around rect: CGRect, ring width: Double) -> CGPath {
    let ring = rect.insetBy(dx: -width, dy: -width)
    let path = CGMutablePath()
    path.addRect(CGRect(x: 0, y: 0, width: size, height: size).insetBy(dx: -size, dy: -size))
    path.addEllipse(in: ring)
    return path
  }

  /// `path` with y flipped in a box of `size`, for a layer whose origin is at the bottom left.
  static func flipped(_ path: CGPath, size: Double) -> CGPath {
    var transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size)
    return path.copy(using: &transform) ?? path
  }
}
