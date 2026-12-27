import Testing

@testable import MacsSharedCore

/// The line's words and cuts (UX wave 4, item 20261123215721): one `label: detail` line, cut
/// to a width of monospaced characters so the file name and the failure survive.
struct TranscriptLineTests {
  @Test func aLineReadsLabelColonDetail() {
    #expect(TranscriptLine(label: "read-file", detail: "a/b.swift").text == "read-file: a/b.swift")
    #expect(TranscriptLine(label: "note").text == "note:")
    let blocked = TranscriptLine(
      label: "blocked", detail: "github.com:443", reason: "not in the network rules",
      isProblem: true)
    #expect(blocked.text == "blocked: github.com:443  not in the network rules")
    let failed = TranscriptLine(label: "run-shell", detail: "swift build", failure: "failed (exit 1)")
    #expect(failed.text == "run-shell: swift build  failed (exit 1)")
  }

  @Test func aPathIsCutInTheMiddleSoTheFileNameSurvives() {
    let path = "Sources/fx-macroscope/Mail/MailBadgeModel.swift"
    #expect(TranscriptLine.cutMiddle(path, to: 100) == path)
    #expect(TranscriptLine.cutMiddle(path, to: path.count) == path)
    let cut = TranscriptLine.cutMiddle(path, to: 36)
    #expect(cut == "Sources/fx-mac…/MailBadgeModel.swift")
    #expect(cut.count == 36)
    #expect(TranscriptLine.cutMiddle(path, to: 30).hasSuffix("/MailBadgeModel.swift"))
    #expect(TranscriptLine.cutMiddle(path, to: 30).count == 30)
    // too narrow for the whole name: its end, with the extension
    let narrow = TranscriptLine.cutMiddle(path, to: 12)
    #expect(narrow == "…Model.swift")
    #expect(narrow.count == 12)
    #expect(TranscriptLine.cutMiddle(path, to: 1) == "…")
    #expect(TranscriptLine.cutMiddle(path, to: 0) == "")
    #expect(TranscriptLine.cutMiddle("MailBadgeModel.swift", to: 10) == "…del.swift")
  }

  @Test func anyOtherDetailIsCutAtItsTail() {
    #expect(TranscriptLine.cutTail("git log --oneline -5", to: 8) == "git log…")
    #expect(TranscriptLine.cutTail("short", to: 8) == "short")
    #expect(TranscriptLine.cutTail("anything", to: 0) == "")
    #expect(TranscriptLine.cutTail("anything", to: 1) == "…")
  }

  @Test func aLineThatFitsIsWhole() {
    let line = TranscriptLine(label: "read-file", detail: "a/b.swift", failure: "failed (exit 1)")
    let fitted = line.fit(columns: 80)
    #expect(fitted.label == "read-file:")
    #expect(fitted.detail == "a/b.swift")
    #expect(fitted.failure == "failed (exit 1)")
    #expect(fitted.reason == nil)
  }

  @Test func theFailureKeepsItsWidthAndTheCommandGivesWay() {
    let line = TranscriptLine(
      label: "run-shell", detail: "swift build --product fx-macroscope --configuration release",
      failure: "failed (exit 1)")
    // label 10 + gap 1 + failure 15 + gap 2 = 28, so 12 columns are left for the detail
    let fitted = line.fit(columns: 40)
    #expect(fitted.failure == "failed (exit 1)")
    #expect(fitted.detail == "swift build…")
    #expect(fitted.label == "run-shell:")
    // never narrower than the label and the failure
    let tiny = line.fit(columns: 5)
    #expect(tiny.label == "run-shell:" && tiny.failure == "failed (exit 1)" && tiny.detail == "")
  }

  @Test func aPathLineKeepsItsFileNameWhenCut() {
    let line = TranscriptLine(
      label: "edit-file", detail: "Sources/fx-macroscope/Views/SidebarRow.swift", cut: .middle)
    let fitted = line.fit(columns: 40)
    #expect(fitted.detail.hasSuffix("/SidebarRow.swift"))
    #expect(fitted.detail.count == 40 - 10 - 1)
  }

  @Test func theReasonGivesWayBeforeTheDetail() {
    let line = TranscriptLine(
      label: "blocked", detail: "github.com:443", reason: "not in the network rules",
      isProblem: true)
    let wide = line.fit(columns: 80)
    #expect(wide.detail == "github.com:443" && wide.reason == "not in the network rules")
    // label 8 + gap 1 + detail 14 + gap 2 = 25: 10 columns of reason at 35
    let medium = line.fit(columns: 35)
    #expect(medium.detail == "github.com:443")
    #expect(medium.reason == "not in th…")
    // no room for the reason: it goes, the detail stays whole
    let narrow = line.fit(columns: 24)
    #expect(narrow.detail == "github.com:443" && narrow.reason == nil)
    // then the detail is cut
    #expect(line.fit(columns: 15).detail == "githu…")
  }

  @Test func variantAIsTheStyleOfTheLines() {
    #expect(TranscriptStyle.lineLabelShare == 0.50)
    #expect(TranscriptStyle.lineDetailShare == 0.80)
    #expect(TranscriptStyle.lineLabelShare < TranscriptStyle.lineDetailShare, "the label recedes")
    #expect(TranscriptStyle.lineGap == 5)
    #expect(TranscriptStyle.lineGap < TranscriptStyle.innerGap && TranscriptStyle.lineGap < TranscriptStyle.entryGap)
  }

  @Test func aLongFailureIsCutSoItNeverCrowdsOutTheCommand() {
    let line = TranscriptLine(
      label: "edit-file", detail: "a.swift",
      failure: "failed: " + String(repeating: "x", count: 100))
    #expect(line.failure?.count == TranscriptLine.failureLimit)
    #expect(line.failure?.hasSuffix("…") == true)
    #expect(TranscriptLine(label: "x", failure: "failed").failure == "failed")
  }
}
