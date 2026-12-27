import Foundation
import Testing

@testable import MacsSharedCore

/// The composer's status block: the chain's words, the context level and the cache ring.
struct StatusChainTests {
  @Test func stepsJoinWithTheMarkAndNoneGivesNil() {
    #expect(StatusChain.text(["Claude Code", "anthropic", "large"]) == "Claude Code  ›  anthropic  ›  large")
    #expect(StatusChain.text(["Claude Code", " ", ""]) == "Claude Code")
    #expect(StatusChain.text([]) == nil)
  }

  @Test func theModelNameDropsClaudeAndTheVendorPath() {
    #expect(StatusChain.modelName("claude-opus-5-5") == "opus-5-5")
    #expect(StatusChain.modelName("glm-5p3") == "glm-5p3")
    #expect(StatusChain.modelName("zai/GLM-5p3") == "glm-5p3")
    #expect(StatusChain.modelName("") == nil)
    #expect(StatusChain.modelName(nil) == nil)
  }

  @Test func tierAndModelShowOnlyWhatIsThere() {
    #expect(StatusChain.tierAndModel(tier: "large", model: "claude-opus-5-5") == "large (opus-5-5)")
    #expect(StatusChain.tierAndModel(tier: "large", model: nil) == "large")
    #expect(StatusChain.tierAndModel(tier: nil, model: "opus-5-5") == "opus-5-5")
    #expect(StatusChain.tierAndModel(tier: "", model: "") == nil)
  }

  @Test func theDiscTextIsWholeMinutesRoundedUp() {
    #expect(CacheRing.discText(left: 37 * 60) == "37 min")
    #expect(CacheRing.discText(left: 36 * 60 + 1) == "37 min")
    #expect(CacheRing.discText(left: 3600) == "60 min")
    #expect(CacheRing.discText(left: 7200) == "120 min")
    #expect(CacheRing.discText(left: 60) == "1 min")
    #expect(CacheRing.discText(left: 59) == "<1 min")
    #expect(CacheRing.discText(left: 1) == "<1 min")
    #expect(CacheRing.discText(left: 0) == "cold")
    #expect(CacheRing.discText(left: -5) == "cold")
  }

  @Test func theBlueIsSweptAwayClockwiseFromTwelve() {
    #expect(CacheRing.sweepStartDegrees(left: 3600) == 0, "a full pie")
    #expect(CacheRing.sweepStartDegrees(left: 7200) == 0)
    #expect(CacheRing.sweepStartDegrees(left: 2700) == 90, "the top right quarter gone")
    #expect(CacheRing.sweepStartDegrees(left: 1800) == 180)
    #expect(CacheRing.sweepStartDegrees(left: 900) == 270)
    #expect(CacheRing.sweepStartDegrees(left: 0) == 360)
    #expect(CacheRing.sweepStartDegrees(left: -5) == 360)
  }

  @Test func theDiscIsBlueThenOrangeThenRedThenCold() {
    #expect(CacheRing.level(left: 3600) == .normal)
    #expect(CacheRing.level(left: 13 * 60) == .normal)
    #expect(CacheRing.level(left: 12 * 60) == .orange)
    #expect(CacheRing.level(left: 7 * 60) == .orange)
    #expect(CacheRing.level(left: 6 * 60) == .red)
    #expect(CacheRing.level(left: 1) == .red)
    #expect(CacheRing.level(left: 0) == .cold)
    #expect(CacheRing.level(left: -1) == .cold)
  }

  @Test func theContextLevelChangesAt80And90() {
    #expect(ContextLevel(percent: 79) == .normal)
    #expect(ContextLevel(percent: 80) == .high)
    #expect(ContextLevel(percent: 89) == .high)
    #expect(ContextLevel(percent: 90) == .full)
    #expect(ContextLevel(percent: 120) == .full)
  }
}
