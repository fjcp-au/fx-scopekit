import Foundation
import MacsSharedCore
import MicroProtocol
import SwiftUI
import Testing

@testable import MacsSharedSwiftUI

/// The composer's status block: its spoken label and the bar's colours.
struct ComposerStatusViewTests {
  @Test func theBlockIsReadAsOneLabelInTodaysWords() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let cache = CacheCountdown(expiresAt: now.addingTimeInterval(52 * 60 + 10), now: now)
    let spoken = ComposerStatusView.spoken(
      chain: StatusChain.text(["Claude Code", "anthropic", "large (opus-5-5)"]),
      contextPercent: 62, cache: cache)
    #expect(spoken == "Claude Code, anthropic, large (opus-5-5), 62% of context, cache 52m")
  }

  @Test func aPartWithNothingKnownIsLeftOut() {
    #expect(ComposerStatusView.spoken(chain: "Claude Code", contextPercent: nil, cache: nil) == "Claude Code")
    #expect(ComposerStatusView.spoken(chain: nil, contextPercent: nil, cache: nil) == "")
  }

  @Test func theLimitsAreSpokenWhenGivenAndLeftOutWhenNil() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let figures = MicaUsageLimits(
      source: "claude-subscription", observedAt: now,
      windows: [.init(name: "seven_day", utilization: 0.61, resetsAt: now.addingTimeInterval(3600))])
    let with = ComposerStatusView.spoken(
      chain: "Claude Code", contextPercent: nil, cache: nil, limits: .figures(figures), now: now)
    #expect(with == "Claude Code, weekly 61%")
    let none = ComposerStatusView.spoken(
      chain: "Claude Code", contextPercent: nil, cache: nil, limits: .notReported, now: now)
    #expect(none == "Claude Code, no usage limits reported")
    #expect(ComposerStatusView.spoken(chain: "Claude Code", contextPercent: nil, cache: nil) == "Claude Code")
  }

  @Test func theLevelColorsAreSecondaryOrangeRed() {
    #expect(UsageGauge.Level.normal.color == Color.secondary)
    #expect(UsageGauge.Level.warning.color == Color.orange)
    #expect(UsageGauge.Level.error.color == Color.red)
  }

  @Test func theLineShowsTheShortPercentAndTheTooltipsKeepOfContext() {
    #expect(ComposerStatusView.percentText(42) == "42%")
    let spoken = ComposerStatusView.spoken(chain: nil, contextPercent: 42, cache: nil)
    #expect(spoken == "42% of context")
  }

  @Test func anEstimateIsDrawnWithATildeAndSpokenAsAbout() {
    #expect(ComposerStatusView.percentText(38, estimate: true) == "~38%")
    #expect(ComposerStatusView.percentText(38) == "38%")
    let spoken = ComposerStatusView.spoken(
      chain: nil, contextPercent: 38, contextEstimate: true, cache: nil)
    #expect(spoken == "about 38% of context")
  }

  @Test func theDiscIsBlueOrangeRedAndHasNoPieWhenCold() {
    #expect(CacheRingView.pieColor(.normal) == Color.standardBlue)
    #expect(CacheRingView.pieColor(.orange) == Color.orange)
    #expect(CacheRingView.pieColor(.red) == Color.red)
    #expect(CacheRingView.pieColor(.cold) == nil)
  }

  @Test func theBlueIsSweptAwayClockwiseFromTwelve() {
    let rect = CGRect(x: 0, y: 0, width: 100, height: 100)
    let topRight = CGPoint(x: 75, y: 25)
    let bottomRight = CGPoint(x: 75, y: 75)
    let bottomLeft = CGPoint(x: 25, y: 75)
    let topLeft = CGPoint(x: 25, y: 25)
    let full = CacheRingView.piePath(in: rect, startDegrees: 0)
    #expect([topRight, bottomRight, bottomLeft, topLeft].allSatisfy { full.contains($0) })
    // A quarter gone: the top right goes first.
    let quarter = CacheRingView.piePath(in: rect, startDegrees: 90)
    #expect(!quarter.contains(topRight))
    #expect([bottomRight, bottomLeft, topLeft].allSatisfy { quarter.contains($0) })
    // Half gone: then the bottom right.
    let half = CacheRingView.piePath(in: rect, startDegrees: 180)
    #expect(!half.contains(topRight) && !half.contains(bottomRight))
    #expect(half.contains(bottomLeft) && half.contains(topLeft))
    // Three quarters gone: the top left is last.
    let last = CacheRingView.piePath(in: rect, startDegrees: 270)
    #expect(last.contains(topLeft))
    #expect(!last.contains(topRight) && !last.contains(bottomRight) && !last.contains(bottomLeft))
  }

  @Test func theBarIsBlueThenOrangeThenRed() {
    #expect(ComposerStatusView.barColor(.normal) == Color.standardBlue)
    #expect(ComposerStatusView.barColor(.high) == Color.orange)
    #expect(ComposerStatusView.barColor(.full) == Color.red)
  }
}
