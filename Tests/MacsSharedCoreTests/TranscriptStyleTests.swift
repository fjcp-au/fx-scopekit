import Testing

@testable import MacsSharedCore

@Suite struct TranscriptStyleTests {
  @Test func thereAreTwoFontSizesAndTheSecondIsTwoPointsSmaller() {
    #expect(TranscriptStyle().bodySize == 15)
    #expect(TranscriptStyle().secondarySize == 13)
    #expect(TranscriptStyle(bodySize: 12).secondarySize == 10)
    #expect(TranscriptStyle(bodySize: 10).secondarySize == 9, "never below 9")
  }

  @Test func theChevronColumnAndItsGapAreOneIndentStep() {
    #expect(TranscriptStyle.chevronWidth + TranscriptStyle.railGap == TranscriptStyle.indent)
  }

  @Test func theEntryGapIsWiderThanTheInnerGap() {
    #expect(TranscriptStyle.entryGap > TranscriptStyle.innerGap)
  }

  @Test func headingsAreSetByWeightNeverBySize() {
    #expect(TranscriptStyle.headingWeight(level: 1) == .bold)
    #expect(TranscriptStyle.headingWeight(level: 2) == .bold)
    #expect(TranscriptStyle.headingWeight(level: 3) == .semibold)
    #expect(TranscriptStyle.headingWeight(level: 6) == .semibold)
  }

  @Test func aNoticeIsRedOnlyWhenItIsAProblem() {
    #expect(TranscriptStyle.noticeTone(isProblem: true) == .problem)
    #expect(TranscriptStyle.noticeTone(isProblem: false) == .secondary)
  }

  @Test func onlyAnUnsandboxedCallWearsAColourAndAFailureIsRed() {
    #expect(TranscriptStyle.toolTone(attention: .plain) == .primary)
    #expect(TranscriptStyle.toolTone(attention: .warn) == .primary, "was green")
    #expect(TranscriptStyle.toolTone(attention: .stop) == .caution)
    #expect(TranscriptStyle.toolTone(attention: .stop, failed: true) == .problem)
    #expect(TranscriptStyle.toolTone(attention: .plain, failed: true) == .problem)
  }

  @Test func theApprovalPromptDoesNotClashWithItsButton() {
    #expect(TranscriptStyle.approvalPromptTone == .primary)
    #expect(TranscriptStyle.approveButtonTone == .accent)
    #expect(TranscriptStyle.approvalPromptTone != .problem)
  }

  @Test func theInputBlueIsThirtyPercentAccentOverTheBackground() {
    #expect(TranscriptStyle.humanInputAccentShare == 0.3)
    let onWhite = TranscriptStyle.humanInputBlend(accent: 0, background: 1)
    let onBlack = TranscriptStyle.humanInputBlend(accent: 1, background: 0)
    #expect(abs(onWhite - 0.7) < 1e-9, "an accent channel of 0 on white keeps 70% of the white")
    #expect(abs(onBlack - 0.3) < 1e-9, "an accent channel of 1 on black is 30%")
  }

  @Test func theInputBlueOfAChannelBothShareIsThatChannel() {
    for value in [0.0, 0.25, 0.5, 1.0] {
      let blended = TranscriptStyle.humanInputBlend(accent: value, background: value)
      #expect(abs(blended - value) < 1e-9)
    }
  }
}

@Suite struct TranscriptTableTests {
  static let charWidth = 10.0
  static func widths(_ rows: [[String]], _ available: Double, padding: Double = 0)
    -> TranscriptTable.Widths
  {
    TranscriptTable.columnWidths(
      rows: rows, available: available, charWidth: charWidth, cellPadding: padding, headerWeight: 1)
  }

  @Test func aNarrowTableKeepsEveryWordWhole() {
    let rows = [["Notifications", "Authorization"], ["Notifications", "Authorization"]]
    let result = Self.widths(rows, 100)
    #expect(!result.fits)
    #expect(result.widths == [130, 130], "each keeps its longest word")
  }

  @Test func theColumnsShareWhatIsLeftBeyondTheirLongestWords() {
    // minimums 40 and 30; ideals 90 and 110 (a phrase wraps at its spaces)
    let rows = [["aaaa bbbb", "ccc ddd eee"]]
    let result = Self.widths(rows, 100)
    #expect(result.fits)
    #expect(abs(result.total - 100) < 0.001)
    #expect(result.widths[0] >= 40 && result.widths[1] >= 30)
  }

  @Test func aWideTableFillsTheWidthInProportionToTheIdeals() {
    let rows = [["ab", "abcd"]]  // ideals 20 and 40
    let result = Self.widths(rows, 120)
    #expect(result.fits)
    #expect(result.widths == [40, 80])
  }

  @Test func theCellPaddingCountsOnBothSides() {
    let result = Self.widths([["abc"]], 1000, padding: 8)
    #expect(Self.widths([["abc"]], 0, padding: 8).widths == [46], "30 + 8 + 8")
    #expect(result.widths == [1000])
  }

  @Test func anUnboundedWidthAsksForTheNarrowest() {
    let rows = [["one two", "three"]]
    #expect(Self.widths(rows, .infinity).widths == [30, 50])
    #expect(Self.widths(rows, 0).widths == [30, 50])
  }

  @Test func aHeaderWordKeepsItsWholeWidthInTheBolderFace() {
    let rows = [["Queue", "n"], ["a", "b"]]
    let plain = Self.widths(rows, 10)
    #expect(plain.widths == [50, 10])
    let bold = TranscriptTable.columnWidths(
      rows: rows, available: 10, charWidth: 10, cellPadding: 0, headerWeight: 1.25)
    #expect(bold.widths[0] == 62.5, "the header word, 5 characters at 1.25")
    #expect(!bold.fits, "narrower than the word: scrolls sideways, never breaks it")
    let body = TranscriptTable.columnWidths(
      rows: [["a"], ["Queue"]], available: 10, charWidth: 10, cellPadding: 0, headerWeight: 1.25)
    #expect(body.widths == [50], "only the first row is weighted")
  }

  @Test func aCallerThatPassesNoWeightStillKeepsHeaderWordsWhole() {
    // macs's static rows pass no weight: the default is the semibold one
    for word in ["Queue", "Paused"] {
      let result = TranscriptTable.columnWidths(
        rows: [[word, "Notes"], ["x", "a long note that is wide"]], available: 40, charWidth: 10,
        cellPadding: 0)
      #expect(result.widths[0] >= Double(word.count) * 10 * TranscriptTable.semiboldWeight)
      #expect(!result.fits)
    }
  }

  @Test func aMeasuredWordSetsTheColumnMinimum() {
    let rows = [["Paused", "Item"], ["x", "a wide cell here"]]
    let result = TranscriptTable.columnWidths(
      rows: rows, available: 30, charWidth: 10, cellPadding: 4,
      wordWidth: { word, header in Double(word.count) * (header ? 14 : 9) })
    #expect(result.widths[0] == 6 * 14 + 8, "the header word as measured, plus padding")
    #expect(result.widths[1] == 4 * 14 + 8, "`Item` as a header beats the 4-letter body words")
    #expect(!result.fits)
  }

  @Test func anEmptyTableHasNoColumns() {
    #expect(Self.widths([], 100).widths.isEmpty)
    #expect(Self.widths([["", ""]], 100).widths == [50, 50])
  }
}
