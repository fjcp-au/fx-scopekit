import Foundation
import MacsSharedCore
import Testing

/// The busy actions: the mark after 100 ms, the 10 s cap and the end report, with no real time
/// (103856).
@MainActor
@Suite struct BusyActionsTests {
  private let archive = BusyKey(action: "archive", target: "a")

  private func settle() async {
    for _ in 0..<20 { await Task.yield() }
  }

  private func hold(_ busy: BusyActions) {
    busy.sleep = { _ in try? await Task.sleep(for: .seconds(3600)) }
  }

  @Test func aSecondActionOnTheSameTargetIsRefused() {
    let busy = BusyActions()
    hold(busy)
    #expect(busy.begin(archive))
    #expect(!busy.begin(archive), "the same action twice")
    #expect(!busy.begin(BusyKey(action: "rename", target: "a")), "a different action, same row")
    #expect(busy.begin(BusyKey(action: "archive", target: "b")), "another target is free")
    busy.end(archive)
    #expect(busy.begin(BusyKey(action: "rename", target: "a")), "free again once it ends")
  }

  @Test func heldUnderTheThresholdTheMarkNeverShows() async {
    let busy = BusyActions()
    hold(busy)
    _ = busy.begin(archive)
    await settle()
    #expect(busy.isBusy("a"), "busy from the click")
    #expect(!busy.isShown("a"), "but nothing shown yet")
    busy.end(archive)
    await settle()
    #expect(!busy.isShown("a"), "ended before 100 ms: never shown")
  }

  @Test func theMarkShowsPastTheThresholdAndGoesOnEnd() async {
    let busy = BusyActions()
    busy.sleep = { duration in
      if duration == BusyActions.showAfter { return }
      try? await Task.sleep(for: .seconds(3600))
    }
    _ = busy.begin(archive)
    await settle()
    #expect(busy.isShown("a"))
    busy.end(archive)
    #expect(!busy.isBusy("a") && !busy.isShown("a"))
  }

  @Test func aKeyNobodyEndsIsFreedAtTheCapAndTheCallbackSaysSo() async {
    let busy = BusyActions()
    var reports: [BusyEnded] = []
    busy.ended = { reports.append($0) }
    busy.sleep = { _ in }
    _ = busy.begin(archive)
    await settle()
    #expect(!busy.isBusy("a"))
    #expect(reports.map(\.outcome) == [.capped])
    #expect(reports.first?.key == archive)
  }

  @Test func anEndReportsTheTimeHeldAndTheOutcome() {
    let busy = BusyActions()
    hold(busy)
    let clock = Clock()
    busy.now = { clock.date }
    var reports: [BusyEnded] = []
    busy.ended = { reports.append($0) }
    _ = busy.begin(archive)
    clock.date = clock.date.addingTimeInterval(0.25)
    busy.end(archive, outcome: .refused)
    #expect(reports.first?.outcome == .refused)
    #expect(reports.first?.held == 0.25)
    busy.end(archive)
    #expect(reports.count == 1, "ending twice reports once")
  }

  @Test func theLogLineHasActionAndQuotedTargetApart() {
    let ended = BusyEnded(
      key: BusyKey(action: "open", target: "/a b/c.txt"), held: 1.5, outcome: .done)
    #expect(ended.line == "busy end action=open target=\"/a b/c.txt\" held=1500ms outcome=done")
  }

  @Test func aLostHarnessEndsEveryKeyAsLost() {
    let busy = BusyActions()
    hold(busy)
    var reports: [BusyEnded] = []
    busy.ended = { reports.append($0) }
    _ = busy.begin(archive)
    _ = busy.begin(BusyKey(action: "stop", target: "b"))
    busy.endAll()
    #expect(reports.map(\.outcome) == [.lost, .lost])
    #expect(!busy.isBusy("a") && !busy.isBusy("b"))
  }
}

/// A clock the test moves by hand.
private final class Clock: @unchecked Sendable {
  var date = Date(timeIntervalSinceReferenceDate: 1000)
}
