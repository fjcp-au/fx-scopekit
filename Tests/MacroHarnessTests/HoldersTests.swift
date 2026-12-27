import Foundation
import MacroHarness
import Testing

/// The mail board and the folder list a front end holds (code split D, piece 5).
@MainActor
struct HoldersTests {
  // MARK: Mail waiting

  private func message(_ line: String) -> HarnessMessage {
    HarnessMessage(line: line) ?? .unknown(type: "undecoded")
  }

  private func waiting(_ microspace: String, _ conversation: String?, _ count: Int, _ reason: String = "stopped")
    -> HarnessMessage
  {
    let conversation = conversation.map { #","conversation":"\#($0)""# } ?? ""
    return message(
      #"{"type":"mail-waiting","microspace":"\#(microspace)"\#(conversation),"count":\#(count),"reason":"\#(reason)"}"#
    )
  }

  private func cleared(_ microspace: String, _ conversation: String?) -> HarnessMessage {
    let conversation = conversation.map { #","conversation":"\#($0)""# } ?? ""
    return message(#"{"type":"mail-cleared","microspace":"\#(microspace)"\#(conversation)}"#)
  }

  @Test func aWaitingSetsAnEntryAndAClearRemovesIt() {
    let board = HarnessMailBoard()
    #expect(board.receive(waiting("ms", "c1", 2)))
    #expect(board.receive(waiting("ms", nil, 1, "no-agent")))
    #expect(board.waiting[HarnessMailKey(microspace: "ms", conversation: "c1")]
      == HarnessMailWaiting(count: 2, reason: .stopped))
    #expect(board.waiting[HarnessMailKey(microspace: "ms", conversation: nil)]?.reason == .noAgent)
    #expect(board.entries == 2)
    #expect(board.messages == 3)
    #expect(board.receive(cleared("ms", "c1")))
    #expect(board.entries == 1)
    // A clear of what isn't there changes nothing.
    #expect(!board.receive(cleared("ms", "c1")))
  }

  @Test func theSameWaitingAgainDoesNotChangeTheBoardButANewCountDoes() {
    let board = HarnessMailBoard()
    #expect(board.receive(waiting("ms", "c1", 2)))
    #expect(!board.receive(waiting("ms", "c1", 2)))
    #expect(board.receive(waiting("ms", "c1", 3)))
    #expect(board.messages == 3)
    #expect(board.receive(waiting("ms", "c1", 3, "held-elsewhere")))
  }

  @Test func otherMessagesAreNotTheBoardsBusinessAndResetEmptiesIt() {
    let board = HarnessMailBoard()
    #expect(!board.receive(message(#"{"type":"pong"}"#)))
    board.receive(waiting("ms", "c1", 2))
    board.reset()
    #expect(board.waiting.isEmpty)
    board.reset()
    #expect(board.entries == 0)
  }

  // MARK: Folders

  /// A client whose requests are recorded and answered by hand.
  @MainActor
  final class Rig {
    let recorder = ClientTests.Recorder()
    let client: HarnessClient
    let list: HarnessFolderList

    init() {
      let recorder = recorder
      let client = HarnessClient(write: recorder.write, deliver: recorder.deliver)
      self.client = client
      list = HarnessFolderList(client: { client })
    }

    func req(_ n: Int) async -> String {
      for _ in 0..<300 where recorder.written.count < n { try? await Task.sleep(for: .milliseconds(10)) }
      let line = recorder.written[n - 1]
      let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
      return object?["req"] as? String ?? ""
    }

    func answer(_ req: String, _ names: [String]) {
      let items = names.map { #"{"location":"\#($0)","name":"\#($0)"}"# }.joined(separator: ",")
      client.receive(line: #"{"type":"microspaces","req":"\#(req)","items":[\#(items)]}"#)
    }
  }

  private func changed(_ names: [String]) -> HarnessMessage {
    let items = names.map { #"{"location":"\#($0)","name":"\#($0)"}"# }.joined(separator: ",")
    return message(#"{"type":"microspaces-changed","items":[\#(items)]}"#)
  }

  @Test func aListIsTakenAndNoneIsNotEmpty() async {
    let rig = Rig()
    #expect(rig.list.items == nil)
    let task = Task { await rig.list.refresh() }
    rig.answer(await rig.req(1), ["a", "b"])
    #expect(await task.value)
    #expect(rig.list.items?.map(\.location) == ["a", "b"])
  }

  @Test func aRefusalKeepsTheLastList() async {
    let rig = Rig()
    let first = Task { await rig.list.refresh() }
    rig.answer(await rig.req(1), ["a"])
    _ = await first.value
    let second = Task { await rig.list.refresh() }
    rig.client.receive(line: #"{"type":"error","req":"\#(await rig.req(2))","message":"no"}"#)
    #expect(await second.value == false)
    #expect(rig.list.items?.map(\.location) == ["a"])
  }

  @Test func aChangedBroadcastOvertakesAReplyAskedBeforeIt() async {
    let rig = Rig()
    let task = Task { await rig.list.refresh() }
    let req = await rig.req(1)
    #expect(rig.list.receive(changed(["new"])))
    rig.answer(req, ["old"])
    #expect(await task.value == false)
    #expect(rig.list.items?.map(\.location) == ["new"])
  }

  @Test func aReplyFromBeforeTheKindChangedIsDroppedAndTheKindEmptiesTheList() async {
    let rig = Rig()
    rig.list.receive(changed(["a"]))
    let task = Task { await rig.list.refresh() }
    let req = await rig.req(1)
    rig.list.setAnonymous(true)
    #expect(rig.list.items == nil)
    #expect(rig.list.anonymous)
    rig.answer(req, ["macro"])
    #expect(await task.value == false)
    #expect(rig.list.items == nil)
    // The same kind again leaves the list alone.
    rig.list.receive(changed(["x"]))
    rig.list.setAnonymous(true)
    #expect(rig.list.items?.map(\.location) == ["x"])
  }

  @Test func onlyTheLatestRefreshCountsAndClearDropsOneInFlight() async {
    let rig = Rig()
    let first = Task { await rig.list.refresh() }
    let firstReq = await rig.req(1)
    let second = Task { await rig.list.refresh() }
    let secondReq = await rig.req(2)
    rig.answer(secondReq, ["b"])
    #expect(await second.value)
    rig.answer(firstReq, ["a"])
    #expect(await first.value == false)
    #expect(rig.list.items?.map(\.location) == ["b"])

    let third = Task { await rig.list.refresh() }
    let thirdReq = await rig.req(3)
    rig.list.clear()
    rig.answer(thirdReq, ["c"])
    #expect(await third.value == false)
    #expect(rig.list.items == nil)
  }

  @Test func otherMessagesAreNotTheListsBusiness() {
    let rig = Rig()
    #expect(!rig.list.receive(message(#"{"type":"pong"}"#)))
    #expect(rig.list.items == nil)
  }
}
