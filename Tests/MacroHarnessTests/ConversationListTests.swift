import Foundation
import MacroHarness
import Testing

/// The list a front end holds: when it asks again, which reply counts, and what is gone.
@MainActor
struct ConversationListTests {
  /// A client whose requests are recorded and answered by hand.
  @MainActor
  final class Rig {
    let recorder = ClientTests.Recorder()
    let client: HarnessClient
    let list: HarnessConversationList

    init() {
      let recorder = recorder
      let client = HarnessClient(write: recorder.write, deliver: recorder.deliver)
      self.client = client
      list = HarnessConversationList(client: { client })
    }

    /// The `req` of the `n`th request written (1-based), once it has been.
    func req(_ n: Int) async -> String {
      for _ in 0..<300 where recorder.written.count < n { try? await Task.sleep(for: .milliseconds(10)) }
      let line = recorder.written[n - 1]
      let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
      return object?["req"] as? String ?? ""
    }

    func answer(_ req: String, items: [String]) {
      client.receive(
        line: #"{"type":"conversations","req":"\#(req)","items":[\#(items.joined(separator: ","))]}"#)
    }

    func refuse(_ req: String, _ message: String) {
      client.receive(line: #"{"type":"error","req":"\#(req)","message":"\#(message)"}"#)
    }

    /// How many requests have gone, after giving a started task its turn.
    func written() async -> Int {
      try? await Task.sleep(for: .milliseconds(50))
      return recorder.written.count
    }
  }

  /// One item of a `conversations` reply; `running` is the session running it.
  static func item(_ stamp: String, running: String? = nil) -> String {
    let session = running.map { #","session":"\#($0)""# } ?? ""
    return #"{"location":"ms","id":"\#(stamp)-x","stamp":"\#(stamp)","short":"x","active_elsewhere":false\#(session)}"#
  }

  /// Takes a first list.
  private func listed(_ rig: Rig, _ items: [String]) async {
    let task = Task { await rig.list.refresh() }
    rig.answer(await rig.req(rig.recorder.written.count + 1), items: items)
    #expect(await task.value)
  }

  // MARK: Asking

  @Test func thereIsNoListUntilOneComesAndEmptyIsNotNone() async {
    let rig = Rig()
    #expect(rig.list.items == nil)
    #expect(rig.list.inactive() == [])
    await listed(rig, [])
    #expect(rig.list.items == [])
  }

  @Test func theInactiveOnesAreThoseNoSessionRunsInTheListsOrder() async {
    let rig = Rig()
    await listed(
      rig, [Self.item("a"), Self.item("b", running: "s1"), Self.item("c"), Self.item("d")])
    #expect(rig.list.inactive().map(\.stamp) == ["a", "c", "d"])
    // A live session names one the list was behind on.
    #expect(rig.list.inactive(excluding: ["c"]).map(\.stamp) == ["a", "d"])
  }

  @Test func onlyTheLatestReplyCounts() async {
    let rig = Rig()
    let first = Task { await rig.list.refresh() }
    let firstReq = await rig.req(1)
    let second = Task { await rig.list.refresh() }
    let secondReq = await rig.req(2)
    rig.answer(secondReq, items: [Self.item("new")])
    #expect(await second.value)
    rig.answer(firstReq, items: [Self.item("old")])
    #expect(await first.value == false)
    #expect(rig.list.items?.map(\.stamp) == ["new"])
  }

  @Test func aFailureKeepsTheLastList() async {
    let rig = Rig()
    await listed(rig, [Self.item("a")])
    let task = Task { await rig.list.refresh() }
    rig.refuse(await rig.req(2), "busy")
    #expect(await task.value == false)
    #expect(rig.list.items?.map(\.stamp) == ["a"])
    // A reply that isn't a list at all is a failure too.
    let odd = Task { await rig.list.refresh() }
    rig.client.receive(line: #"{"type":"pong","req":"\#(await rig.req(3))"}"#)
    #expect(await odd.value == false)
    #expect(rig.list.items?.map(\.stamp) == ["a"])
  }

  @Test func withoutAClientNothingIsAskedOrTaken() async {
    let list = HarnessConversationList(client: { nil })
    #expect(await list.refresh() == false)
    list.changed()
    #expect(list.items == nil)
  }

  // MARK: The triggers

  @Test func aSessionEndingAsksAgainOnlyOnceThereIsAList() async {
    let rig = Rig()
    rig.list.sessionEnded()
    #expect(await rig.written() == 0)
    await listed(rig, [Self.item("a")])
    rig.list.sessionEnded()
    #expect(await rig.written() == 2)
  }

  @Test func aSessionMovingToAnotherConversationAsksAgain() async {
    let rig = Rig()
    await listed(rig, [Self.item("a")])
    rig.list.sessionUpdated(conversationBefore: "a", now: "a")
    rig.list.sessionUpdated(conversationBefore: "a", now: nil)
    #expect(await rig.written() == 1)
    rig.list.sessionUpdated(conversationBefore: "a", now: "b")
    #expect(await rig.written() == 2)
    rig.list.sessionUpdated(conversationBefore: nil, now: "c")
    #expect(await rig.written() == 3)
  }

  // MARK: Deleting

  @Test func aConversationMICADeletedIsHiddenUntilAListLacksIt() async {
    let rig = Rig()
    await listed(rig, [Self.item("a"), Self.item("b")])
    rig.list.wasDeleted(stamp: "a")
    #expect(rig.list.inactive().map(\.stamp) == ["b"])
    // A list sent before the deletion still has it: still hidden.
    await listed(rig, [Self.item("a"), Self.item("b")])
    #expect(rig.list.inactive().map(\.stamp) == ["b"])
    // One that doesn't: it is forgotten, so a conversation of the same stamp is shown again.
    await listed(rig, [Self.item("b")])
    await listed(rig, [Self.item("a"), Self.item("b")])
    #expect(rig.list.inactive().map(\.stamp) == ["a", "b"])
  }

  @Test func deletingOneHidesItAtOnceAndAsksAgain() async {
    let rig = Rig()
    await listed(rig, [Self.item("a"), Self.item("b")])
    let task = Task { await rig.list.delete(conversation: "a-x", location: "ms") }
    let req = await rig.req(2)
    rig.client.receive(
      line:
        #"{"type":"conversation-removed","req":"\#(req)","location":"ms","conversation":"a-x","mail_recipient_cleared":false}"#
    )
    let result = await task.value
    #expect(
      result
        == .success(
          HarnessConversationRemoval(location: "ms", conversation: "a-x")))
    #expect(rig.list.items?.map(\.stamp) == ["b"])
    #expect(await rig.written() == 3)
    // The list asked for after it still shows it, sent before it was gone: hidden.
    rig.answer(await rig.req(3), items: [Self.item("a"), Self.item("b")])
    try? await Task.sleep(for: .milliseconds(50))
    #expect(rig.list.inactive().map(\.stamp) == ["b"])
  }

  @Test func aRefusedDeleteChangesNothing() async {
    let rig = Rig()
    await listed(rig, [Self.item("a")])
    let task = Task { await rig.list.delete(conversation: "a", location: "ms") }
    rig.refuse(await rig.req(2), "conversation not deleted (locked): device busy")
    #expect(
      await task.value
        == .failure(HarnessCallFailure(message: "conversation not deleted (locked): device busy")))
    #expect(rig.list.inactive().map(\.stamp) == ["a"])
    #expect(await rig.written() == 2)
  }

  // MARK: Archiving

  private static let helloWithArchive =
    #"{"type":"hello","protocol":1,"version":"1.130.0","kinds":["agent"],"root":"/r","client":1,"features":["archive-conversation"]}"#

  @Test func archivingOneHidesItAtOnceAndAsksAgain() async {
    let rig = Rig()
    rig.client.receive(line: Self.helloWithArchive)
    await listed(rig, [Self.item("a"), Self.item("b")])
    let task = Task { await rig.list.archive(conversation: "a-x", location: "ms") }
    let req = await rig.req(2)
    #expect(rig.recorder.written[1].contains(#""type":"archive-conversation""#))
    rig.client.receive(
      line:
        #"{"type":"conversation-archived","req":"\#(req)","location":"ms","conversation":"a-x","archived":"z_archive/x.agent","mail_recipient_cleared":false}"#
    )
    #expect(
      await task.value
        == .success(
          HarnessConversationArchive(
            location: "ms", conversation: "a-x", archived: "z_archive/x.agent")))
    #expect(rig.list.items?.map(\.stamp) == ["b"])
    #expect(await rig.written() == 3)
    // A list sent before the archive still has it: hidden.
    rig.answer(await rig.req(3), items: [Self.item("a"), Self.item("b")])
    try? await Task.sleep(for: .milliseconds(50))
    #expect(rig.list.inactive().map(\.stamp) == ["b"])
  }

  @Test func aRefusedArchiveChangesNothing() async {
    let rig = Rig()
    rig.client.receive(line: Self.helloWithArchive)
    await listed(rig, [Self.item("a")])
    let task = Task { await rig.list.archive(conversation: "a", location: "ms") }
    rig.refuse(await rig.req(2), "a is running here: stop it first")
    #expect(
      await task.value
        == .failure(HarnessCallFailure(message: "a is running here: stop it first")))
    #expect(rig.list.inactive().map(\.stamp) == ["a"])
    #expect(await rig.written() == 2)
  }

  // MARK: Renaming

  private static let helloWithRename =
    #"{"type":"hello","protocol":1,"version":"1.125.0","kinds":["agent"],"root":"/r","client":1,"features":["rename-conversation"]}"#

  @Test func renamingAsksForTheListAgainAndKeepsTheStamp() async {
    let rig = Rig()
    rig.client.receive(line: Self.helloWithRename)
    await listed(rig, [Self.item("a"), Self.item("b")])
    let task = Task {
      await rig.list.rename(conversation: "a", location: "ms", name: "new name")
    }
    let req = await rig.req(2)
    #expect(rig.recorder.written[1].contains(#""type":"rename-conversation""#))
    rig.client.receive(
      line:
        #"{"type":"conversation-renamed","req":"\#(req)","location":"ms","conversation":"a-x","renamed":"a-new-name","stamp":"a"}"#
    )
    #expect(
      await task.value
        == .success(
          HarnessConversationRename(
            location: "ms", conversation: "a-x", renamed: "a-new-name", stamp: "a")))
    #expect(await rig.written() == 3, "the list is asked for again")
    rig.answer(await rig.req(3), items: [Self.item("a"), Self.item("b")])
    try? await Task.sleep(for: .milliseconds(50))
    #expect(rig.list.inactive().map(\.stamp) == ["a", "b"], "a rename hides nothing")
  }

  @Test func aRefusedRenameChangesNothingAndKeepsItsReason() async {
    let rig = Rig()
    rig.client.receive(line: Self.helloWithRename)
    await listed(rig, [Self.item("a")])
    let task = Task {
      await rig.list.rename(conversation: "a", location: "ms", name: "dup")
    }
    let req = await rig.req(2)
    rig.client.receive(
      line:
        #"{"type":"error","req":"\#(req)","message":"another conversation already has that name","reason":"name-taken"}"#
    )
    #expect(
      await task.value
        == .failure(
          HarnessCallFailure(
            message: "another conversation already has that name", reason: "name-taken")))
    #expect(rig.list.inactive().map(\.stamp) == ["a"])
    #expect(await rig.written() == 2, "no re-read after a refusal")
  }

  @Test func renamingWithoutTheFeatureSendsNothing() async {
    let rig = Rig()
    await listed(rig, [Self.item("a")])
    #expect(
      await rig.list.rename(conversation: "a", location: "ms", name: "n")
        == .failure(HarnessCallFailure(message: "the hub does not offer rename-conversation")))
    #expect(await rig.written() == 1)
  }

  // MARK: Forgetting

  @Test func clearingDropsTheListAndAnAnswerInFlight() async {
    let rig = Rig()
    await listed(rig, [Self.item("a")])
    let task = Task { await rig.list.refresh() }
    let req = await rig.req(2)
    rig.list.clear()
    #expect(rig.list.items == nil)
    rig.answer(req, items: [Self.item("b")])
    #expect(await task.value == false)
    #expect(rig.list.items == nil)
  }

  @Test func lastActiveComesFromTheList() async {
    let rig = Rig()
    let task = Task { await rig.list.refresh() }
    rig.answer(
      await rig.req(1),
      items: [#"{"location":"ms","id":"a-x","stamp":"a","short":"x","active_elsewhere":false,"last_active":1794481363}"#])
    #expect(await task.value)
    #expect(rig.list.lastActive(stamp: "a") == Date(timeIntervalSince1970: 1_794_481_363))
    #expect(rig.list.lastActive(stamp: "nope") == nil)
  }
}
