import MacsSharedCore
import SwiftUI
import Testing

@testable import MacsSharedSwiftUI

struct MacrospaceIconViewTests {
  @Test(arguments: [Font.TextStyle.body, .headline, .title3, .subheadline, .caption])
  func theBaseSizeIsTheCubeSymbolsHeight(style: Font.TextStyle) throws {
    let height = try #require(MacrospaceIconView.symbolHeight(style))
    #expect(MacrospaceIconView.baseSize(style) == height)
    #expect(height > 8 && height < 40)
  }

  @Test func aStartingLooksIconPulses() {
    #expect(MacrospaceIconView(look: NavState.starting.look).pulses)
    #expect(!MacrospaceIconView(look: NavLook.standard(for: .resting)).pulses)
    #expect(!MacrospaceIconView(look: NavState.starting.look, animates: false).animates)
  }

  @Test func itFadesOnlyWhenItPulsesMayAnimateAndReduceMotionIsOff() {
    for pulses in [true, false] {
      for animates in [true, false] {
        for reduceMotion in [true, false] {
          let fades = MacrospaceIconView.isPulsing(
            pulses: pulses, animates: animates, reduceMotion: reduceMotion)
          #expect(fades == (pulses && animates && !reduceMotion))
        }
      }
    }
  }

  @Test func theFadeGoesFromFullToTheSharedLowPoint() {
    #expect(MacrospaceIconView.opacity(pulsing: true, dimmed: false) == 1)
    #expect(
      MacrospaceIconView.opacity(pulsing: true, dimmed: true) == NavMotion.pulse.lowOpacity)
    #expect(MacrospaceIconView.opacity(pulsing: false, dimmed: true) == 1)
  }

  @Test func theBiggerTheTextStyleTheBiggerTheIcon() {
    #expect(
      MacrospaceIconView.baseSize(.largeTitle) > MacrospaceIconView.baseSize(.body)
        && MacrospaceIconView.baseSize(.body) > MacrospaceIconView.baseSize(.caption2))
  }
}
