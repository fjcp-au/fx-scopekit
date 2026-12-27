import Foundation
import MacroHarness
import Observation
import Testing

#if canImport(Observation)
  /// The session registry (code split D, piece 7): the `list` reply and the broadcasts
  /// merged once.
  @MainActor
  struct SessionRegistryTests {
    /// A transport that keeps each request until the test answers it, so a broadcast can
    /// come while a `list` is out.
    final class Held: HarnessTransport, @unchecked Sendable {
      private let lock = NSLock()
      private var waiting: [(req: String, done: @Sendable (HarnessTransportAnswer) -> Void)] = []

      func send(
        line: String, req: String, answer done: @escaping @Sendable (HarnessTransportAnswer) -> Void
      ) {
        lock.lock()
        waiting.append((req, done))
        lock.unlock()
      }

      var pending: Int {
        lock.lock()
        defer { lock.unlock() }
        return waiting.count
      }

      /// Answers the oldest request with `text`, `REQ` standing for its `req`.
      func answer(_ text: String) {
        lock.lock()
        let next = waiting.isEmpty ? nil : waiting.removeFirst()
        lock.unlock()
        guard let next else { return }
        let line = text.replacingOccurrences(of: "REQ", with: next.req)
        next.done(HarnessMessage(line: line).map { .reply($0) } ?? .failed("unreadable"))
      }
    }

    private func session(_ id: String, kind: String = "agent", location: String = "ms") -> String {
      #"{"session":"\#(id)","kind":"\#(kind)","location":"\#(location)","watchers":1}"#
    }

    private func list(_ items: String...) -> String {
      #"{"type":"sessions","req":"REQ","sessions":[\#(items.joined(separator: ","))]}"#
    }

    private func message(_ line: String) -> HarnessMessage {
      HarnessMessage(line: line)!
    }

    private func started(_ id: String, kind: String = "agent", location: String = "ms")
      -> HarnessMessage
    {
      message(
        #"{"type":"session-started","session":"\#(id)","kind":"\#(kind)","location":"\#(location)"}"#)
    }

    private func updated(_ id: String, state: String, conversation: String? = nil) -> HarnessMessage {
      let stamp = conversation.map { #","conversation":"\#($0)""# } ?? ""
      return message(
        #"{"type":"session-updated","session":"\#(id)","summary":{"state":"\#(state)"\#(stamp)}}"#)
    }

    private func ended(_ id: String, reason: String = "exited", replacedBy: String? = nil)
      -> HarnessMessage
    {
      let next = replacedBy.map { #","replaced_by":"\#($0)""# } ?? ""
      return message(
        #"{"type":"session-ended","session":"\#(id)","reason":"\#(reason)"\#(next)}"#)
    }

    private func rig() -> (HarnessSessionRegistry, Held) {
      let held = Held()
      let client = HarnessClient(transport: held, deliver: { _ in })
      return (HarnessSessionRegistry(client: { client }), held)
    }

    /// Lets the `Task` a stream opening starts get its request out.
    private func settle(_ held: Held) async {
      for _ in 0..<50 where held.pending == 0 { await Task.yield() }
    }

    // MARK: The hello

    @Test func theEditorIsOfferedOnlyWhenTheHelloListsIt() {
      let (registry, _) = rig()
      #expect(!registry.offersEditors, "before any hello")
      registry.receive(
        message(
          #"{"type":"hello","protocol":1,"version":"1.99.0","kinds":["agent","viewer"],"root":"/r","client":3}"#
        ))
      #expect(registry.offersViewers)
      #expect(!registry.offersEditors, "an older hub")
      registry.receive(
        message(
          #"{"type":"hello","protocol":1,"version":"2.0.0","kinds":["agent","viewer","editor"],"root":"/r","client":3}"#
        ))
      #expect(registry.offersEditors)
    }

    @Test func theHelloGivesTheCapabilities() {
      let (registry, _) = rig()
      let event = registry.receive(
        message(
          #"{"type":"hello","protocol":1,"version":"1.99.0","kinds":["agent","terminal"],"root":"/r","client":3}"#
        ))
      #expect(event == .hello)
      #expect(registry.kinds == ["agent", "terminal"])
      #expect(registry.offers("agent"))
      #expect(!registry.offers("viewer"))
      #expect(registry.version == "1.99.0")
      #expect(registry.root == "/r")
    }

    // MARK: Broadcasts

    @Test func anUpdateThatChangesNothingTellsNoOne() {
      let (registry, _) = rig()
      registry.receive(started("s1"))
      registry.receive(updated("s1", state: "working"))
      var told = 0
      registry.onChange = { told += 1 }
      final class Flag: @unchecked Sendable { var set = false }
      let written = Flag()
      withObservationTracking { _ = registry.sessions } onChange: { written.set = true }
      registry.receive(updated("s1", state: "working"))
      #expect(told == 0)
      #expect(!written.set, "sessions is not written, so no reader redraws")
      registry.receive(updated("s1", state: "idle"))
      #expect(told == 1)
      registry.receive(ended("s1"))
      registry.receive(started("s2"))
      #expect(registry.info("s2") != nil)
      #expect(registry.info("s1") == nil)
    }

    @Test func broadcastsKeepTheSessions() {
      let (registry, _) = rig()
      registry.receive(started("s1"))
      registry.receive(started("s2", kind: "terminal"))
      #expect(registry.sessions.map(\.session) == ["s1", "s2"])
      registry.receive(updated("s1", state: "working"))
      #expect(registry.summary("s1")?.state == "working")
      registry.receive(ended("s1"))
      #expect(registry.sessions.map(\.session) == ["s2"])
      #expect(registry.hasEnded("s1"))
    }

    @Test func aKindItDoesNotTakeIsLeftOut() {
      let (registry, _) = rig()
      registry.takes = { $0 == "agent" }
      #expect(registry.receive(started("s1", kind: "mover")) == nil)
      #expect(registry.sessions.isEmpty)
    }

    @Test func anUpdateOfAnUnknownSessionIsNotInvented() {
      let (registry, _) = rig()
      registry.receive(updated("s9", state: "idle"))
      #expect(registry.sessions.isEmpty)
    }

    @Test func statusTimesChangeWithTheStatusOnly() {
      let (registry, _) = rig()
      var clock = Date(timeIntervalSince1970: 1000)
      registry.now = { clock }
      registry.receive(started("s1"))
      #expect(registry.statusSeen["s1"] == clock)
      registry.receive(updated("s1", state: "working"))
      #expect(registry.statusSeen["s1"] == clock)
      clock = Date(timeIntervalSince1970: 2000)
      registry.receive(updated("s1", state: "working", conversation: "c1"))
      #expect(registry.statusSeen["s1"] == Date(timeIntervalSince1970: 1000))
      registry.receive(updated("s1", state: "idle"))
      #expect(registry.statusSeen["s1"] == clock)
    }

    @Test func anUpdateSaysWhatItsConversationWasBefore() {
      let (registry, _) = rig()
      registry.receive(started("s1"))
      registry.receive(updated("s1", state: "idle", conversation: "c1"))
      let event = registry.receive(updated("s1", state: "idle", conversation: "c2"))
      guard case .updated(_, let summary, let before)? = event else {
        Issue.record("not an update")
        return
      }
      #expect(summary.conversation == "c2")
      #expect(before == "c1")
    }

    // MARK: The list and the broadcasts

    @Test func aListReplyReplacesTheSessions() async {
      let (registry, held) = rig()
      registry.receive(started("s1"))
      async let outcome = registry.refresh()
      await settle(held)
      held.answer(list(session("s2")))
      #expect(await outcome.listed)
      #expect(registry.sessions.map(\.session) == ["s2"])
      #expect(registry.listedSinceOpen)
    }

    @Test func aSessionThatStartedWhileTheListWasOutSurvivesItsReply() async {
      let (registry, held) = rig()
      async let outcome = registry.refresh()
      await settle(held)
      registry.receive(started("s2"))
      held.answer(list(session("s1")))
      _ = await outcome
      #expect(Set(registry.sessions.map(\.session)) == ["s1", "s2"])
    }

    @Test func aSessionThatEndedWhileTheListWasOutStaysGone() async {
      let (registry, held) = rig()
      registry.receive(started("s1"))
      async let outcome = registry.refresh()
      await settle(held)
      registry.receive(ended("s1"))
      held.answer(list(session("s1"), session("s2")))
      _ = await outcome
      #expect(registry.sessions.map(\.session) == ["s2"])
    }

    @Test func aSummaryThatCameWhileTheListWasOutIsLaidOverIt() async {
      let (registry, held) = rig()
      async let outcome = registry.refresh()
      await settle(held)
      registry.receive(updated("s1", state: "working"))
      held.answer(list(session("s1")))
      _ = await outcome
      #expect(registry.summary("s1")?.state == "working")
    }

    @Test func aFailedListLeavesTheSessionsAlone() async {
      let (registry, held) = rig()
      registry.receive(started("s1"))
      async let outcome = registry.refresh()
      await settle(held)
      held.answer(#"{"type":"error","req":"REQ","message":"no"}"#)
      #expect(await outcome.listed == false)
      #expect(registry.sessions.map(\.session) == ["s1"])
    }

    @Test func aListIsNotKeptAgainstTheBroadcastsOfTheNextOne() async {
      let (registry, held) = rig()
      async let first = registry.refresh()
      await settle(held)
      registry.receive(started("s2"))
      held.answer(list(session("s1")))
      _ = await first
      async let second = registry.refresh()
      await settle(held)
      held.answer(list(session("s1")))
      _ = await second
      #expect(registry.sessions.map(\.session) == ["s1"])
    }

    // MARK: A new client

    @Test func aNewClientForgetsTheEndedSessions() async {
      let (registry, held) = rig()
      registry.receive(started("s1"))
      registry.receive(ended("s1"))
      let task = registry.streamOpened(resumed: false)
      await settle(held)
      held.answer(list(session("s1", location: "other")))
      let outcome = await task.value
      #expect(outcome.listed)
      #expect(registry.sessions.map(\.session) == ["s1"])
      #expect(registry.listedSinceOpen)
    }

    @Test func aResumedClientKeepsTheEndedSessions() async {
      let (registry, held) = rig()
      registry.receive(started("s1"))
      registry.receive(ended("s1"))
      let task = registry.streamOpened(resumed: true)
      await settle(held)
      held.answer(list(session("s1")))
      let outcome = await task.value
      #expect(outcome.first == nil)
      #expect(registry.sessions.isEmpty)
    }

    @Test func theFirstListConfirmsWhatWasHeld() async {
      let (registry, held) = rig()
      registry.receive(started("s1"))
      registry.receive(started("s2"))
      registry.receive(started("s3", location: "a"))
      let task = registry.streamOpened(resumed: false)
      await settle(held)
      // s1 is the same; s2 is gone; s3 names another location now.
      held.answer(list(session("s1"), session("s3", location: "b"), session("s4")))
      let first = await task.value.first
      #expect(first?.confirms("s1") == true)
      #expect(first?.confirms("s2") == false)
      #expect(first?.confirms("s3") == false)
      #expect(first?.confirms("s4") == true)
      #expect(first?.listed("s3")?.location == "b")
    }

    @Test func aConversationThatChangedMeansAnotherSession() async {
      let (registry, held) = rig()
      registry.receive(started("s1"))
      registry.receive(updated("s1", state: "idle", conversation: "c1"))
      let task = registry.streamOpened(resumed: false)
      await settle(held)
      held.answer(
        #"{"type":"sessions","req":"REQ","sessions":[{"session":"s1","kind":"agent","location":"ms","watchers":0,"summary":{"state":"idle","conversation":"c2"}}]}"#
      )
      let first = await task.value.first
      #expect(first?.confirms("s1") == false)
    }

    @Test func aSessionStartedHereSinceTheStreamOpenedIsConfirmed() async {
      let (registry, held) = rig()
      registry.receive(started("s1", location: "a"))
      let task = registry.streamOpened(resumed: false)
      await settle(held)
      registry.adopt(HarnessSessionStart(session: "s1", kind: "agent", location: "b", pid: 7))
      held.answer(list(session("s1", location: "b")))
      let first = await task.value.first
      #expect(first?.confirms("s1") == true)
    }

    @Test func theFirstListSettlesOncePerStream() async {
      let (registry, held) = rig()
      registry.receive(started("s1"))
      let task = registry.streamOpened(resumed: false)
      await settle(held)
      held.answer(list(session("s1")))
      #expect(await task.value.first != nil)
      async let again = registry.refresh()
      await settle(held)
      held.answer(list(session("s1")))
      #expect(await again.first == nil)
    }

    // MARK: Handovers

    @Test func aRestartIsAHandoverToItsSuccessor() {
      let (registry, _) = rig()
      registry.receive(started("s1"))
      registry.receive(started("s2"))
      let event = registry.receive(ended("s1", reason: "restarting", replacedBy: "s2"))
      guard case .ended(let session, _, _, let before, let successor)? = event else {
        Issue.record("not an end")
        return
      }
      #expect(session == "s1")
      #expect(before?.session == "s1")
      #expect(successor == "s2")
      #expect(registry.handovers == ["s1": "s2"])
      #expect(registry.sessions.map(\.session) == ["s2"])
    }

    @Test func aSwitchIsAHandoverToItsSuccessorToo() {
      let (registry, _) = rig()
      registry.receive(started("s1"))
      registry.receive(started("s2"))
      let event = registry.receive(ended("s1", reason: "switching", replacedBy: "s2"))
      guard case .ended(_, _, _, _, let successor)? = event else {
        Issue.record("not an end")
        return
      }
      #expect(successor == "s2")
      #expect(registry.handovers == ["s1": "s2"])
      #expect(registry.sessions.map(\.session) == ["s2"])
    }

    @Test func aSwitchWithNoReplacementHasNoSuccessor() {
      let (registry, _) = rig()
      registry.receive(started("s1"))
      let event = registry.receive(ended("s1", reason: "switching"))
      guard case .ended(_, _, _, _, let successor)? = event else {
        Issue.record("not an end")
        return
      }
      #expect(successor == nil)
      #expect(registry.handovers.isEmpty)
    }

    @Test func anOrdinaryEndHasNoSuccessor() {
      let (registry, _) = rig()
      registry.receive(started("s1"))
      let event = registry.receive(ended("s1"))
      guard case .ended(_, _, _, _, let successor)? = event else {
        Issue.record("not an end")
        return
      }
      #expect(successor == nil)
      #expect(registry.handovers.isEmpty)
    }

    @Test func aSessionIsEndingBetweenItsEndingAndItsEnd() {
      let (registry, _) = rig()
      registry.receive(started("s1"))
      registry.receive(
        message(#"{"type":"session-ending","session":"s1","reason":"stopped"}"#))
      #expect(registry.ending == ["s1"])
      #expect(!registry.contains("s1"))
      registry.receive(ended("s1", reason: "stopped"))
      #expect(registry.ending.isEmpty)
    }

    // MARK: Starts in flight

    @Test func trafficIsHeldOnlyWhileAStartIsOut() {
      let (registry, _) = rig()
      let line = updated("s5", state: "working")
      #expect(registry.hold(line, for: "s5") == false)
      registry.beginStart()
      #expect(registry.hold(line, for: "s5"))
      #expect(registry.takeHeld(for: "s5") == [line])
      #expect(registry.takeHeld(for: "s5").isEmpty)
      registry.hold(line, for: "s5")
      registry.endStart()
      #expect(registry.takeHeld(for: "s5").isEmpty)
    }

    @Test func theEndOfASessionDropsWhatWasHeldForIt() {
      let (registry, _) = rig()
      registry.beginStart()
      registry.hold(updated("s5", state: "idle"), for: "s5")
      registry.receive(ended("s5"))
      #expect(registry.takeHeld(for: "s5").isEmpty)
    }

    @Test func anAdoptedSessionIsListedWithItsWatcher() {
      let (registry, _) = rig()
      registry.adopt(HarnessSessionStart(session: "s7", kind: "terminal", location: "/x", pid: 9))
      #expect(registry.info("s7")?.pid == 9)
      #expect(registry.info("s7")?.watchers == 1)
      registry.receive(started("s7", kind: "terminal", location: "/x"))
      #expect(registry.info("s7")?.pid == 9)
    }

    // MARK: Resetting

    @Test func resetForgetsEverythingAndDropsAListStillOut() async {
      let (registry, held) = rig()
      registry.receive(started("s1"))
      registry.receive(ended("s1"))
      async let outcome = registry.refresh()
      await settle(held)
      registry.reset()
      held.answer(list(session("s2")))
      #expect(await outcome.listed == false)
      #expect(registry.sessions.isEmpty)
      #expect(!registry.hasEnded("s1"))
      #expect(registry.kinds.isEmpty)
    }

    @Test func theRegistryTellsItsFrontEndOfEachChange() {
      let (registry, _) = rig()
      var told = 0
      registry.onChange = { told += 1 }
      registry.receive(started("s1"))
      registry.receive(updated("s1", state: "idle"))
      registry.receive(ended("s1"))
      #expect(told >= 3)
    }
  }
#endif
