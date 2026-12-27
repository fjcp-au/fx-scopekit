import SwiftUI
import Testing

@testable import MacsShared
@testable import MacsSharedCore
@testable import MacsSharedSwiftUI

#if os(macOS)
  import AppKit

  @Suite("StandardBlue")
  @MainActor
  struct StandardBlueTests {
    private func rgb(_ color: NSColor, in name: NSAppearance.Name) -> [CGFloat] {
      var out: [CGFloat] = []
      NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
        let c = color.usingColorSpace(.sRGB)!
        out = [c.redComponent, c.greenComponent, c.blueComponent]
      }
      return out
    }

    @Test func itIsTheSystemAccentInLightAndDark() {
      for name in [NSAppearance.Name.aqua, .darkAqua] {
        #expect(rgb(StandardBlue.nsColor, in: name) == rgb(.controlAccentColor, in: name))
        let swiftUI = NSColor(Color.standardBlue)
        #expect(rgb(swiftUI, in: name) == rgb(.controlAccentColor, in: name))
      }
    }

    @Test func aTintOnAnEnclosingViewDoesNotChangeIt() {
      func pixel(_ view: some View) -> [CGFloat] {
        let renderer = ImageRenderer(content: view.frame(width: 4, height: 4))
        renderer.scale = 1
        guard let image = renderer.cgImage else { return [] }
        let rep = NSBitmapImageRep(cgImage: image)
        guard let c = rep.colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB) else { return [] }
        return [c.redComponent, c.greenComponent, c.blueComponent].map { ($0 * 100).rounded() }
      }
      let plain = pixel(Color.standardBlue)
      #expect(!plain.isEmpty)
      #expect(pixel(Color.standardBlue.tint(.orange)) == plain)
    }

    @Test func aLinkRunsColorIsTheStandardBlue() {
      let runs = [MarkdownBlock.Run(text: "docs", linkDestination: "https://example.com")]
      let segment = TranscriptRunView.segments(runs, style: TranscriptStyle()).first
      #expect(segment?.link != nil)
      let colors = segment?.text.runs.map(\.foregroundColor) ?? []
      #expect(!colors.isEmpty)
      #expect(colors.allSatisfy { $0 == Color.standardBlue })
    }

    @Test func theAccentToneIsTheStandardBlue() {
      #expect(TranscriptStyle.Tone.accent.color == Color.standardBlue)
    }
  }
#endif
