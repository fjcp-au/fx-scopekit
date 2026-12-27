import Testing

@testable import MacsSharedCore

struct CompactionSummaryTests {
  @Test func theRowNamesTheFiguresWhenBothAreKnown() {
    #expect(
      CompactionSummary(preTokens: 266_842, postTokens: 5623).text
        == "Earlier conversation summarised · 266,842 → 5,623 tokens")
    #expect(
      CompactionSummary(preTokens: 41250, postTokens: 6120, approximate: true).text
        == "Earlier conversation summarised · ~41,250 → ~6,120 tokens")
    #expect(CompactionSummary(preTokens: 999, postTokens: 1_000_000).figures == "999 → 1,000,000 tokens")
  }

  @Test func withoutBothFiguresTheRowIsTheTitleAlone() {
    #expect(CompactionSummary().text == "Earlier conversation summarised")
    #expect(CompactionSummary(preTokens: 10).text == CompactionSummary.title)
  }

  @Test func itOpensOnlyWithASummary() {
    #expect(CompactionSummary(summary: "S").canExpand)
    #expect(!CompactionSummary().canExpand)
  }

  @Test func theNoticesOfEachCoreAreRead() throws {
    let claude = try #require(CompactionSummary(notice: "[compacted: 266842 → 5623 tokens]"))
    #expect(claude.preTokens == 266_842 && claude.postTokens == 5623 && !claude.approximate)
    #expect(claude.noticeFolded && claude.summary == nil)
    let micro = try #require(CompactionSummary(notice: "[compacted: ~41250 -> ~6120 tokens]"))
    #expect(micro.preTokens == 41250 && micro.postTokens == 6120 && micro.approximate)
    let mixed = try #require(CompactionSummary(notice: "[compacted: 41250 -> ~6120 tokens]"))
    #expect(mixed.approximate)
    #expect(CompactionSummary(notice: "[compacted: 10 messages]") == nil, "no figures: no notice")
    #expect(CompactionSummary(notice: "[compacting while idle, before the prompt cache expires]") == nil)
    #expect(CompactionSummary(notice: "compacted: 1 → 2 tokens") == nil)
  }

  @Test func foldingANoticeFillsOnlyMissingFigures() {
    let known = CompactionSummary(preTokens: 100, postTokens: 10, summary: "S")
    let folded = known.folding(notice: "[compacted: ~5 -> ~1 tokens]")
    #expect(folded.preTokens == 100 && folded.postTokens == 10 && !folded.approximate)
    #expect(folded.noticeFolded && folded.summary == "S")
    let filled = CompactionSummary(summary: "S").folding(notice: "[compacted: 5 → 1 tokens]")
    #expect(filled.text == "Earlier conversation summarised · 5 → 1 tokens")
  }
}
