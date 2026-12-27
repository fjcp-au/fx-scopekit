import Foundation
import MacroHarness
import Testing

@Suite struct AuditAlarmLogTests {
  private let head: (seq: Int, hash: String)? = (seq: 493_282, hash: "3fa9c1d2e5f60718")

  private func line(_ alarm: AuditAlarm, settled: String? = "direct") -> String {
    AuditAlarmLog.line(
      event: "raised", alarm: alarm, highest: 495_722, head: head, frame: "page", settled: settled)
  }

  @Test func eachKindGivesALineWithItsNumbers() {
    let tail = "highest 495722 frame-head 493282 head-hash 3fa9c1d2 frame page settled direct"
    #expect(line(.hashChanged(seq: 7)) == "alarm raised kind hashChanged seq 7 \(tail)")
    #expect(line(.entryMissing(seq: 8)) == "alarm raised kind entryMissing seq 8 \(tail)")
    #expect(
      line(.logRestarted(seen: 495_722, head: 493_282))
        == "alarm raised kind logRestarted seen 495722 head 493282 \(tail)")
    #expect(
      line(.firstKeptBackwards(was: 9, now: 4))
        == "alarm raised kind firstKeptBackwards was 9 now 4 \(tail)")
    #expect(line(.firstKeptMismatch(seq: 5)) == "alarm raised kind firstKeptMismatch seq 5 \(tail)")
    #expect(
      line(.chainBroken(seq: 6, kind: "gap"))
        == "alarm raised kind chainBroken seq 6 break gap \(tail)")
    #expect(
      line(.firstKeptPastHead(kept: 12, head: 3))
        == "alarm raised kind firstKeptPastHead kept 12 head 3 \(tail)")
  }

  @Test func theHeadHashIsCutToEightAndAMissingHeadSaysNone() {
    let text = AuditAlarmLog.line(
      event: "held", alarm: .hashChanged(seq: 1), highest: 2, head: nil, frame: "timer")
    #expect(text == "alarm held kind hashChanged seq 1 highest 2 frame-head none head-hash none frame timer")
  }
}
