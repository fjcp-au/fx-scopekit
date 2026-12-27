import CoreGraphics
import Foundation
import Testing

@testable import MacsShared

struct MacrospaceIconTests {
  /// The alpha (0...255) at a point of the 16-unit box.
  private func alpha(_ image: CGImage, _ x: Double, _ y: Double) -> Int {
    let data = image.dataProvider!.data! as Data
    let col = Int(x / 16 * Double(image.width))
    let row = Int(y / 16 * Double(image.height))
    return Int(data[row * image.bytesPerRow + col * 4 + 3])
  }

  @Test func theCubesSitWhereTheDesignPutsThemAndStayInTheBox() {
    let cubes = MacrospaceIcon.cubes
    #expect(cubes == [.init(cx: 8, cy: 4.325), .init(cx: 4.25, cy: 10.0625), .init(cx: 11.75, cy: 10.0625)])
    let points = cubes.flatMap(\.outline)
    #expect(points.allSatisfy { $0.x >= 0 && $0.x <= 16 && $0.y >= 0 && $0.y <= 16 })
    let back = cubes[0].outline
    #expect(back[0] == CGPoint(x: 8, y: 4.325 - 2.0625))
    #expect(back[3] == CGPoint(x: 8, y: 4.325 + 2.0625 + 3.675))
    #expect(cubes[0].faceLines.count == 2)
    #expect(cubes[0].faceLines[1] == [CGPoint(x: 8, y: 4.325 + 2.0625), CGPoint(x: 8, y: 4.325 + 2.0625 + 3.675)])
  }

  @Test func theImageIsATemplateOfTheSizeAsked() {
    for style in [MacrospaceIcon.Style.fill, .outline] {
      for size in [16.0, 64] {
        let image = MacrospaceIcon.image(pointSize: size, style: style)
        #expect(image.size == CGSize(width: size, height: size))
        #if os(macOS)
          #expect(image.isTemplate)
        #else
          #expect(image.renderingMode == .alwaysTemplate)
        #endif
        let bitmap = MacrospaceIcon.bitmap(pointSize: size, style: style)
        #expect(bitmap?.width == Int(size) * MacrospaceIcon.bitmapScale)
      }
    }
    #expect(MacrospaceIcon.bitmap(pointSize: 0, style: .fill) == nil)
  }

  @Test(arguments: [16.0, 64.0])
  func theFilledFormIsSolidWithGapsRoundTheFrontCubes(size: Double) throws {
    let image = try #require(MacrospaceIcon.bitmap(pointSize: size, style: .fill))
    // Each cube's top face is ink.
    #expect(alpha(image, 8, 4.325) == 255)
    #expect(alpha(image, 4.25, 10.0625) == 255)
    #expect(alpha(image, 11.75, 10.0625) == 255)
    // The side faces are ink, the front edge between them is a gap.
    #expect(alpha(image, 2.5, 14) == 255)
    #expect(alpha(image, 4.25, 14) == 0)
    // The two front cubes meet at x = 8: the gap is centred there, ink on both sides.
    #expect(alpha(image, 8, 12) == 0)
    #expect(alpha(image, 7.3, 12) == 255)
    #expect(alpha(image, 8.7, 12) == 255)
    // Past the cubes' foot the common edge's cut runs on, and the corner stays clear.
    #expect(alpha(image, 8, 14.1) == 0)
    // Outside the cubes is clear.
    #expect(alpha(image, 0.1, 0.1) == 0)
  }

  @Test func theThreeCubesShowTheSameHeightInTheFilledForm() throws {
    let image = try #require(MacrospaceIcon.bitmap(pointSize: 64, style: .fill))
    /// The ink's extent down a column: first to last row with ink, in box units.
    func height(at x: Double) -> Double {
      let rows = stride(from: 0.0, to: 16.0, by: 0.05).filter { alpha(image, x, $0) > 128 }
      return (rows.last ?? 0) - (rows.first ?? 0)
    }
    // One step right of each cube's front edge (left of it for the right cube): the same
    // place on each cube's own geometry.
    let back = height(at: 9)
    let left = height(at: 5.25)
    let right = height(at: 10.75)
    #expect(back > 5)
    #expect(abs(back - left) < 0.3 && abs(back - right) < 0.3)
  }

  @Test(arguments: [16.0, 64.0])
  func theOutlineFormIsStrokedAndHollow(size: Double) throws {
    let image = try #require(MacrospaceIcon.bitmap(pointSize: size, style: .outline))
    #expect(alpha(image, 8, 4.325) == 0)  // inside the back cube's top face
    #expect(alpha(image, 2.5, 14) == 0)  // inside a side face
    #expect(alpha(image, 8, 4.325 - 2.0625) > 0)  // the back cube's top corner
    #expect(alpha(image, 4.25 - 3.75, 12) > 0)  // the front-left cube's left edge
  }
}
