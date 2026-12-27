import Foundation
import MicroProtocol
import Testing

/// The composer's sends to a busy agent's queue: the sending chip's states (175624).
@MainActor
struct QueuedSendsTests {
  private let t0 = Date(timeIntervalSince1970: 1_000)

  private func transcript() -> (MicaTranscript, Clock) {
    let clock = Clock(t0)
    let t = MicaTranscript()
    t.now = { clock.date }
    return (t, clock)
  }

  private final class Clock: @unchecked Sendable {
    var date: Date
    init(_ date: Date) { self.date = date }
  }

  private func echo(_ t: MicaTranscript, _ text: String) {
    t.apply(.message(.entry(MicaRecordEntry(seq: 1, at: "t", body: .user(text: text)))))
  }

  @Test func aSendShowsAtOnceAsSending() {
    let (t, _) = transcript()
    let id = t.addQueuedSend(text: "hello")
    #expect(t.queuedSends.map(\.id) == [id])
    #expect(t.queuedSends[0].state == .sending)
    #expect(t.queuedSends[0].text == "hello")
  }

  @Test func noReplyAfterTheSlowTimeIsSlowAndKeepsWaiting() {
    let (t, clock) = transcript()
    t.addQueuedSend(text: "a")
    clock.date = t0.addingTimeInterval(4.9)
    t.tickQueuedSends(slowAfter: 5)
    #expect(t.queuedSends[0].state == .sending)
    clock.date = t0.addingTimeInterval(5)
    t.tickQueuedSends(slowAfter: 5)
    #expect(t.queuedSends[0].state == .slow)
    clock.date = t0.addingTimeInterval(600)
    t.tickQueuedSends(slowAfter: 5)
    #expect(t.queuedSends.map(\.state) == [.slow])
  }

  @Test func theChipStaysAfterTheReplyAndGoesAtTheNextSummary() {
    let (t, _) = transcript()
    let id = t.addQueuedSend(text: "a")
    t.queuedSendsSummary()
    #expect(t.queuedSends.count == 1)
    t.queuedSendReplied(id, queuedID: "q7")
    #expect(t.queuedSends[0].queuedID == "q7")
    t.queuedSendsSummary()
    #expect(t.queuedSends.isEmpty)
  }

  @Test func aSlowSendThatRepliesIsDroppedAtTheSummary() {
    let (t, clock) = transcript()
    let id = t.addQueuedSend(text: "a")
    clock.date = t0.addingTimeInterval(9)
    t.tickQueuedSends(slowAfter: 5)
    #expect(t.queuedSends[0].state == .slow)
    t.queuedSendReplied(id, queuedID: "q1")
    #expect(t.queuedSends[0].state == .sending)
    t.queuedSendsSummary()
    #expect(t.queuedSends.isEmpty)
  }

  @Test func anAppendCarriesItsTargetAndIsDroppedByTheSameRule() {
    let (t, _) = transcript()
    let first = t.addQueuedSend(text: "a")
    let second = t.addQueuedSend(text: "b", appendTarget: "q3")
    #expect(t.queuedSends[1].appendTarget == "q3")
    t.queuedSendReplied(second, queuedID: "q3")
    t.queuedSendsSummary()
    #expect(t.queuedSends.map(\.id) == [first])
  }

  @Test func aRefusalDropsTheChipAndReturnsTheText() {
    let (t, _) = transcript()
    let id = t.addQueuedSend(text: "a")
    t.refusedQueuedSend(id, message: "no")
    #expect(t.queuedSends.isEmpty)
    #expect(t.returnedText?.text == "a")
    #expect(t.entries.contains { $0.content == .status("Not sent: no.") })
  }

  @Test func aLostConnectionMakesOnlyUnrepliedSendsNotSent() {
    let (t, _) = transcript()
    let waiting = t.addQueuedSend(text: "a")
    let replied = t.addQueuedSend(text: "b")
    t.queuedSendReplied(replied, queuedID: "q2")
    t.queuedSendsConnectionLost()
    #expect(t.queuedSends.first { $0.id == waiting }?.state == .notSent)
    #expect(t.queuedSends.first { $0.id == replied }?.state == .sending)
  }

  @Test func aClickPutsANotSentChipBack() {
    let (t, _) = transcript()
    let id = t.addQueuedSend(text: "a")
    t.putBackQueuedSend(id)
    #expect(t.returnedText == nil)
    t.queuedSendsConnectionLost()
    t.putBackQueuedSend(id)
    #expect(t.returnedText?.text == "a")
    #expect(t.queuedSends.isEmpty)
  }

  @Test func reconnectDropsASendTheQueueHolds() {
    let (t, _) = transcript()
    t.addQueuedSend(text: "a")
    t.queuedSendsConnectionLost()
    t.queuedSendsReconnected(queueTexts: ["a"], fieldIsEmpty: true)
    #expect(t.queuedSends.isEmpty)
    #expect(t.returnedText == nil)
  }

  @Test func reconnectDropsASendTheAgentAlreadyTookButNotAnOlderEcho() {
    let (t, clock) = transcript()
    echo(t, "a")  // before the send
    clock.date = t0.addingTimeInterval(1)
    t.addQueuedSend(text: "a")
    t.queuedSendsConnectionLost()
    t.queuedSendsReconnected(queueTexts: [], fieldIsEmpty: true)
    #expect(t.returnedText?.text == "a")
    #expect(t.queuedSends.isEmpty)

    clock.date = t0.addingTimeInterval(2)
    t.addQueuedSend(text: "b")
    t.queuedSendsConnectionLost()
    clock.date = t0.addingTimeInterval(3)
    echo(t, "b")
    let before = t.returnedText
    t.queuedSendsReconnected(queueTexts: [], fieldIsEmpty: true)
    #expect(t.queuedSends.isEmpty)
    #expect(t.returnedText == before)
  }

  @Test func twoSameLinesNeedTwoMatches() {
    let (t, _) = transcript()
    t.addQueuedSend(text: "yes")
    t.addQueuedSend(text: "yes")
    t.queuedSendsConnectionLost()
    t.queuedSendsReconnected(queueTexts: ["yes"], fieldIsEmpty: true)
    #expect(t.returnedText?.text == "yes")
    #expect(t.queuedSends.isEmpty)
  }

  @Test func onlyTheFirstUnmatchedGoesBackAndTheRestStayNotSent() {
    let (t, _) = transcript()
    t.addQueuedSend(text: "a")
    let second = t.addQueuedSend(text: "b")
    t.queuedSendsConnectionLost()
    t.queuedSendsReconnected(queueTexts: [], fieldIsEmpty: true)
    #expect(t.returnedText?.text == "a")
    #expect(t.queuedSends.map(\.id) == [second])
    #expect(t.queuedSends[0].state == .notSent)
  }

  @Test func aFieldWithTextKeepsTheChipNotSent() {
    let (t, _) = transcript()
    t.addQueuedSend(text: "a")
    t.queuedSendsConnectionLost()
    t.queuedSendsReconnected(queueTexts: [], fieldIsEmpty: false)
    #expect(t.returnedText == nil)
    #expect(t.queuedSends.map(\.state) == [.notSent])
  }
}
