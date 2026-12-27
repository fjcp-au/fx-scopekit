import Foundation
import MamaProtocol
import Testing

@MainActor
struct MonitorTests {
  let monitor = MacromailMonitor()

  private func hello(_ protocolVersion: Int = 1) -> MacromailOutput {
    .message(.hello(version: "0.1.0", protocolVersion: protocolVersion, intervalSeconds: 1))
  }

  private func report(_ boxes: [Microbox] = [Microbox(path: "/a", address: "a")])
    -> MacromailOutput
  {
    .message(.microboxes(boxes))
  }

  private func hold(_ id: String, _ reason: HoldReason = .unknownAddress) -> Hold {
    Hold(id: id, path: "/a/.microbox/outbox/\(id)", reason: reason)
  }

  private func delivery(_ id: String) -> Delivery {
    Delivery(
      id: id, from: "a", to: "b", fromPath: "/a/.microbox/archive/\(id)",
      toPath: "/b/.microbox/inbox/\(id)", at: "2026-11-03T09:00:00+11:00")
  }

  private func running() {
    monitor.started()
    _ = monitor.apply(hello())
    _ = monitor.apply(report())
  }

  // MARK: Lifecycle

  @Test func offUntilStartedThenStartingUntilTheFirstReport() {
    #expect(monitor.phase == .off)
    monitor.started(note: "started")
    #expect(monitor.phase == .starting)
    #expect(monitor.apply(hello()) == [])
    #expect(monitor.phase == .starting)
    #expect(monitor.moverVersion == "0.1.0")
    #expect(monitor.intervalSeconds == 1)
    _ = monitor.apply(report())
    #expect(monitor.phase == .watching)
    #expect(monitor.microboxes == [Microbox(path: "/a", address: "a")])
  }

  @Test func anEmptyReportStillMeansWatching() {
    monitor.started()
    _ = monitor.apply(report([]))
    #expect(monitor.phase == .watching)
    #expect(monitor.microboxes.isEmpty)
  }

  @Test func eachReportReplacesTheLast() {
    running()
    _ = monitor.apply(report([Microbox(path: "/z", state: .missing)]))
    #expect(monitor.microboxes == [Microbox(path: "/z", state: .missing)])
  }

  @Test func byeThenExitZeroIsEnded() {
    running()
    _ = monitor.apply(.message(.bye))
    _ = monitor.apply(.exited(0))
    #expect(monitor.phase == .ended)
    #expect(!monitor.phase.isRunning)
  }

  @Test func aFailedExitIsExitedWithTheCodeAndTheCapturedStderr() {
    monitor.started()
    _ = monitor.apply(.diagnostic("settings missing"))
    _ = monitor.apply(.stray("Last login: today"))
    _ = monitor.apply(.exited(1))
    #expect(monitor.phase == .exited(1))
    let errors = monitor.log.compactMap { entry -> String? in
      if case .error(let text) = entry.kind { text } else { nil }
    }
    #expect(
      errors == [
        "fx-macromail exited with code 1 without saying bye",
        "settings missing\nLast login: today",
      ])
  }

  @Test func aFailedRestartSaysByeAndExitsOne() {
    running()
    _ = monitor.apply(.message(.error(message: "settings file missing")))
    _ = monitor.apply(.message(.bye))
    _ = monitor.apply(.exited(1))
    #expect(monitor.phase == .exited(1))
    #expect(
      monitor.log.contains { $0.kind == .error("fx-macromail exited with code 1") })
  }

  @Test func aSignalIsExitedWithoutACode() {
    running()
    _ = monitor.apply(.exited(nil))
    #expect(monitor.phase == .exited(nil))
    #expect(
      monitor.log.contains {
        $0.kind == .error("fx-macromail exited on a signal without saying bye")
      })
  }

  @Test func theStderrOfACleanStopIsntReported() {
    running()
    _ = monitor.apply(.diagnostic("chatter"))
    _ = monitor.apply(.exited(0))
    #expect(!monitor.log.contains { $0.kind == .error("chatter") })
  }

  @Test func aRelaunchStartsAfreshButKeepsTheLog() {
    running()
    _ = monitor.apply(.exited(0))
    monitor.started(note: "restarted")
    #expect(monitor.phase == .starting)
    #expect(monitor.microboxes.isEmpty)
    #expect(monitor.moverVersion == nil)
    #expect(monitor.log.map(\.kind).suffix(2) == [.note("fx-macromail stopped"), .note("restarted")])
  }

  @Test func aLaunchFailureIsFailedToStart() {
    monitor.started()
    #expect(monitor.failedToStart("no such file") == [.inboxes([:])])
    #expect(monitor.phase == .failedToStart("no such file"))
    #expect(monitor.log.last?.kind == .error("couldn't start fx-macromail: no such file"))
  }

  @Test func anotherProtocolIsIncompatibleAndStopsTheMover() {
    monitor.started()
    #expect(monitor.apply(hello(2)) == [.stop])
    #expect(monitor.phase == .incompatible(protocolVersion: 2))
    _ = monitor.apply(report())
    #expect(monitor.phase == .incompatible(protocolVersion: 2), "a report doesn't revive it")
    _ = monitor.apply(.exited(0))
    #expect(monitor.phase == .incompatible(protocolVersion: 2), "nor does its exit")
  }

  @Test func stoppingByHandEndsAndReleasesOnce() {
    running()
    _ = monitor.apply(.message(.held(hold("m.md"))))
    #expect(monitor.stopped() == [.withdraw(id: "m.md"), .inboxes([:])])
    #expect(monitor.phase == .ended)
    #expect(monitor.log.last?.kind == .note("fx-macromail stopped"))
    #expect(monitor.stopped() == [], "already stopped")
  }

  @Test func turningOffClearsTheReport() {
    running()
    _ = monitor.apply(.exited(0))
    monitor.turnedOff()
    #expect(monitor.phase == .off)
    #expect(monitor.microboxes.isEmpty)
  }

  // MARK: Held messages

  @Test func aHoldNotifiesOncePerIdAndHoldingFollows() {
    running()
    #expect(monitor.apply(.message(.held(hold("m.md")))) == [.notify(hold("m.md"))])
    #expect(monitor.phase == .holding)
    #expect(monitor.heldCount == 1)
    // A changed reason is logged and kept, but posts nothing new.
    #expect(monitor.apply(.message(.held(hold("m.md", .recipientDown)))) == [])
    #expect(monitor.held["m.md"]?.reason == .recipientDown)
    #expect(monitor.heldCount == 1)
    #expect(monitor.log.filter { if case .held = $0.kind { true } else { false } }.count == 2)
  }

  @Test func deliveryReleasesAHoldAndPulses() {
    running()
    _ = monitor.apply(.message(.held(hold("m.md"))))
    let now = Date(timeIntervalSince1970: 1000)
    #expect(monitor.apply(.message(.delivered(delivery("m.md"))), now: now) == [.withdraw(id: "m.md")])
    #expect(monitor.phase == .watching)
    #expect(monitor.lastDelivery == now)
    #expect(monitor.log.last?.kind == .delivered(delivery("m.md")))
    #expect(monitor.log.last?.time == now)
  }

  @Test func aDeliveryThatWasntHeldWithdrawsNothing() {
    running()
    #expect(monitor.apply(.message(.delivered(delivery("m.md")))) == [])
  }

  @Test func withdrawalReleasesAHold() {
    running()
    _ = monitor.apply(.message(.held(hold("a.md"))))
    _ = monitor.apply(.message(.held(hold("b.md"))))
    #expect(
      monitor.apply(.message(.withdrawn(id: "a.md", path: "/p"))) == [.withdraw(id: "a.md")])
    #expect(monitor.phase == .holding, "b.md is still held")
    _ = monitor.apply(.message(.withdrawn(id: "b.md", path: "/p")))
    #expect(monitor.phase == .watching)
    #expect(monitor.apply(.message(.withdrawn(id: "b.md", path: "/p"))) == [])
  }

  @Test func aMoverThatStopsReleasesEverythingItHeld() {
    running()
    _ = monitor.apply(.message(.held(hold("b.md"))))
    _ = monitor.apply(.message(.held(hold("a.md"))))
    #expect(
      monitor.apply(.exited(0)) == [.withdraw(id: "a.md"), .withdraw(id: "b.md"), .inboxes([:])])
    #expect(monitor.heldCount == 0)
  }

  // MARK: Inboxes

  @Test func everyReportCountsTheInboxesByPath() {
    running()
    let boxes = [
      Microbox(path: "/a", inbox: 2), Microbox(path: "/b", state: .locked, inbox: 1),
      Microbox(path: "/c"),
    ]
    #expect(monitor.apply(.message(.microboxes(boxes))) == [.inboxes(["/a": 2, "/b": 1, "/c": 0])])
    #expect(monitor.apply(.message(.microboxes([]))) == [.inboxes([:])])
  }

  // MARK: The log

  @Test func errorsAndNotesAreLoggedNewestLast() {
    running()
    _ = monitor.apply(.message(.error(message: "bad request")))
    monitor.note("restart requested")
    #expect(monitor.log.map(\.kind).suffix(2) == [.error("bad request"), .note("restart requested")])
    #expect(Set(monitor.log.map(\.id)).count == monitor.log.count, "ids are unique")
  }

  @Test func theLogKeepsOnlyTheNewest() {
    running()
    for index in 0..<(MacromailMonitor.logLimit + 10) {
      monitor.note("n\(index)")
    }
    #expect(monitor.log.count == MacromailMonitor.logLimit)
    #expect(monitor.log.last?.kind == .note("n\(MacromailMonitor.logLimit + 9)"))
  }

  @Test func unknownEventsChangeNothing() {
    running()
    let before = monitor.log
    #expect(monitor.apply(.message(.unknown(type: "frobnicated"))) == [])
    #expect(monitor.log == before)
    #expect(monitor.phase == .watching)
  }
}
