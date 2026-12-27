import Foundation
import MacroHarness
import Testing

/// The typed calls for the rest of the requests (code split D, piece 6b).
struct RequestsTests {
  /// A client whose transport answers each request with `text`, `REQ` standing for its
  /// `req`, or fails it with `failing`.
  private func client(_ text: String, failing: String? = nil) -> HarnessClient {
    let transport = DecideTests.Answering { req in
      if let failing { return .failed(failing) }
      return HarnessMessage(line: text.replacingOccurrences(of: "REQ", with: req)).map { .reply($0) }
        ?? .failed("unreadable")
    }
    return HarnessClient(transport: transport, deliver: { _ in })
  }

  /// The failure a result carries; nil for a success.
  private func failure<T>(_ result: Result<T, HarnessCallFailure>) -> HarnessCallFailure? {
    if case .failure(let failure) = result { return failure }
    return nil
  }

  private func value<T>(_ result: Result<T, HarnessCallFailure>) -> T? {
    if case .success(let value) = result { return value }
    return nil
  }

  // MARK: Folders and microspaces

  @Test func foldersInALocationAreListedRefusedOrUnexpected() async {
    let listed = value(
      await client(
        #"{"type":"folders","req":"REQ","location":"a","folders":[{"name":"b","location":"a/b","eligible":true},{"name":"c","location":"a/c","eligible":false,"reason":"inside a microspace"}]}"#
      ).folders(in: "a"))
    #expect(
      listed == [
        HarnessFolder(name: "b", location: "a/b", eligible: true, reason: nil),
        HarnessFolder(name: "c", location: "a/c", eligible: false, reason: "inside a microspace"),
      ])
    #expect(
      value(
        await client(#"{"type":"folders","req":"REQ","location":"","folders":[]}"#).folders())
        == [])
    #expect(
      failure(
        await client(#"{"type":"error","req":"REQ","message":"no such folder"}"#)
          .folders(in: "zz")) == HarnessCallFailure(message: "no such folder"))
    #expect(
      failure(await client(#"{"type":"pausing","req":"REQ","session":"s1"}"#).folders())
        == HarnessCallFailure(message: "unexpected answer to list-folders"))
    #expect(failure(await client("", failing: "offline").folders()) != nil)
  }

  @Test func foldersAndMicrospacesAreAnsweredByTheirValues() async {
    #expect(
      value(
        await client(#"{"type":"folder-added","req":"REQ","location":"/a/b"}"#)
          .addFolder(path: "/a/b")) == "/a/b")
    #expect(
      value(
        await client(#"{"type":"folder-removed","req":"REQ","location":"/a/b"}"#)
          .removeFolder(location: "/a/b")) == "/a/b")
    #expect(
      value(
        await client(#"{"type":"microspace-made","req":"REQ","location":"x","address":"xx"}"#)
          .makeMicrospace(location: "x")) == "xx")
    #expect(
      failure(
        await client(
          #"{"type":"relinked","req":"REQ","conversation":"c","location":"x","path":"p.md"}"#
        ).relink(conversation: "c", location: "x", path: "p.md")) == nil)
  }

  @Test func aRepairGivesTheNewPathOrTheReasonItWasRefused() async {
    #expect(
      value(
        await client(
          #"{"type":"relinked","req":"REQ","conversation":"c","location":"x","path":"docs/notes-2.md"}"#
        ).repair(conversation: "c", location: "x")) == "docs/notes-2.md")
    #expect(
      value(
        await client(
          #"{"type":"relinked","req":"REQ","conversation":"c","location":"x","path":"moved/folder"}"#
        ).repair(conversation: "c", location: "x")) == "moved/folder", "a folder's path too")
    #expect(
      failure(
        await client(
          #"{"type":"error","req":"REQ","message":"several files fit","reason":"several-matches"}"#
        ).repair(conversation: "c", location: "x"))
        == HarnessCallFailure(message: "several files fit", reason: "several-matches"))
    #expect(
      failure(
        await client(
          #"{"type":"error","req":"REQ","message":"a session holds it","reason":"held-elsewhere"}"#
        ).repair(conversation: "c", location: "x"))
        == HarnessCallFailure(message: "a session holds it", reason: "held-elsewhere"))
    #expect(
      failure(
        await client(#"{"type":"error","req":"REQ","message":"nothing fits"}"#)
          .repair(conversation: "c", location: "x"))
        == HarnessCallFailure(message: "nothing fits"), "no reason: nil")
    #expect(
      failure(await client(#"{"type":"pong","req":"REQ"}"#).repair(conversation: "c", location: "x"))
        == HarnessCallFailure(message: "unexpected answer to repair"))
    #expect(failure(await client("", failing: "offline").repair(conversation: "c", location: "x")) != nil)
  }

  @Test func aRefusalIsAFailureInTheHarnessWords() async {
    let refused = client(#"{"type":"error","req":"REQ","message":"a session runs there"}"#)
    #expect(
      failure(await refused.removeFolder(location: "/a"))
        == HarnessCallFailure(message: "a session runs there"))
    #expect(
      failure(await refused.makeMicrospace(location: "x"))
        == HarnessCallFailure(message: "a session runs there"))
    #expect(
      failure(await refused.relink(conversation: "c", location: "x", path: "p"))
        == HarnessCallFailure(message: "a session runs there"))
    #expect(
      failure(await client("", failing: "offline").addFolder(path: "/a"))
        == HarnessCallFailure(message: "offline"))
  }

  @Test func theWrongAnswerNamesTheRequest() async {
    let c = client(#"{"type":"pong","req":"REQ"}"#)
    #expect(
      failure(await c.addFolder(path: "/a")) == HarnessCallFailure(message: "unexpected answer to add-folder"))
    #expect(
      failure(await c.unshare()) == HarnessCallFailure(message: "unexpected answer to unshare"))
    #expect(
      failure(await c.pause(session: "s1")) == HarnessCallFailure(message: "unexpected answer to pause"))
  }

  // MARK: Scratch

  @Test func scratchOutcomesAreTyped() async {
    #expect(
      value(
        await client(
          #"{"type":"scratch-made","req":"REQ","location":"/t/s1","name":"s1","session":"x9"}"#
        ).scratchNew()) == .made(location: "/t/s1", name: "s1", session: "x9"))
  }

  @Test func aScratchRefusalIsAFailureWithItsWords() async {
    let c = client(
      #"{"type":"scratch-refused","req":"REQ","reason":"exists","message":"n is taken"}"#)
    #expect(
      failure(await c.scratchNew(name: "n"))
        == HarnessCallFailure(message: "n is taken"))
    let bare = client(#"{"type":"scratch-refused","req":"REQ","reason":"failed","message":"no"}"#)
    #expect(
      failure(await bare.scratchNew())
        == HarnessCallFailure(message: "no"))
    let error = client(#"{"type":"error","req":"REQ","message":"nope"}"#)
    #expect(failure(await error.scratchNew()) == HarnessCallFailure(message: "nope"))
  }

  @Test func aScratchNoteIsTyped() async {
    let made = client(
      #"{"type":"scratch-note-made","req":"REQ","path":"/s/scratch/notes/2026-11-27-104512+0800.md","location":"/s/scratch","id":"e7"}"#
    )
    #expect(
      value(await made.scratchNoteNew())
        == HarnessScratchNote(
          path: "/s/scratch/notes/2026-11-27-104512+0800.md", location: "/s/scratch", session: "e7"))
  }

  @Test func aScratchNoteRefusalIsAFailureWithItsWords() async {
    let refused = client(
      #"{"type":"scratch-refused","req":"REQ","reason":"failed","message":"the folder is not writable"}"#
    )
    #expect(
      failure(await refused.scratchNoteNew())
        == HarnessCallFailure(message: "the folder is not writable"))
    let empty = client(#"{"type":"scratch-refused","req":"REQ","reason":"failed","message":""}"#)
    #expect(
      failure(await empty.scratchNoteNew())
        == HarnessCallFailure(message: "the scratch note request was refused"))
    let wrong = client(#"{"type":"pong","req":"REQ"}"#)
    #expect(
      failure(await wrong.scratchNoteNew())
        == HarnessCallFailure(message: "unexpected answer to the scratch note request"))
    let other = client(
      #"{"type":"scratch-made","req":"REQ","location":"/t/s1","name":"s1","session":"x9"}"#)
    #expect(failure(await other.scratchNoteNew()) != nil, "a scratch-made is not a note")
  }

  @Test func onlyAScratchRequestGoesThroughScratch() async {
    let c = client(#"{"type":"pong","req":"REQ"}"#)
    #expect(
      failure(await c.scratch(.list)) == HarnessCallFailure(message: "not a scratch request"))
    #expect(
      failure(await c.scratch(.scratchNoteNew))
        == HarnessCallFailure(message: "not a scratch request"),
      "a note has its own call, `scratchNoteNew()`")
  }

  // MARK: Sharing

  @Test func shareReturnsThePortAndUnshareSucceeds() async {
    #expect(
      value(
        await client(#"{"type":"shared","req":"REQ","port":5151}"#).share(token: "tok")) == 5151)
    #expect(failure(await client(#"{"type":"unshared","req":"REQ"}"#).unshare()) == nil)
    #expect(
      failure(
        await client(#"{"type":"error","req":"REQ","message":"port in use"}"#)
          .share(port: 5000, token: "tok")) == HarnessCallFailure(message: "port in use"))
  }

  // MARK: Sessions

  @Test func startedAndAttachedAreOneTypedStart() async {
    let started = client(
      #"{"type":"started","req":"REQ","session":"s1","kind":"agent","location":"ms","pid":77}"#)
    #expect(
      value(await started.startSession(kind: "agent", location: "ms"))
        == HarnessSessionStart(session: "s1", kind: "agent", location: "ms", pid: 77))
    let attached = client(
      #"{"type":"attached","req":"REQ","session":"s2","kind":"viewer","location":"ms"}"#)
    #expect(
      value(await attached.startSession(kind: "viewer", location: "ms", payload: "{}"))
        == HarnessSessionStart(session: "s2", kind: "viewer", location: "ms", attached: true))
    #expect(
      value(await attached.attachSession("s2"))
        == HarnessSessionStart(session: "s2", kind: "viewer", location: "ms", attached: true))
    #expect(
      failure(
        await client(#"{"type":"error","req":"REQ","message":"no such kind"}"#)
          .startSession(kind: "x", location: "ms")) == HarnessCallFailure(message: "no such kind"))
  }

  @Test func closingASessionIsDetachOrStop() async {
    #expect(
      failure(
        await client(#"{"type":"detached","req":"REQ","session":"s1"}"#).detach(session: "s1"))
        == nil)
    #expect(
      failure(await client(#"{"type":"stopped","req":"REQ","session":"s1"}"#).stop(session: "s1"))
        == nil)
    #expect(
      failure(
        await client(#"{"type":"error","req":"REQ","session":"s1","message":"gone"}"#)
          .stop(session: "s1")) == HarnessCallFailure(message: "gone"))
  }

  /// A transport that answers every request with a `queued` and keeps the lines it was sent.
  private final class Recording: HarnessTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [String] = []
    var lines: [String] { lock.withLock { kept } }
    let answer: String
    init(answer: String) { self.answer = answer }
    func send(
      line: String, req: String, answer done: @escaping @Sendable (HarnessTransportAnswer) -> Void
    ) {
      lock.withLock { kept.append(line) }
      done(
        HarnessMessage(line: answer.replacingOccurrences(of: "REQ", with: req))
          .map { .reply($0) } ?? .failed("unreadable"))
    }
  }

  /// The JSON object a sent line holds.
  private func object(_ line: String) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] ?? [:]
  }

  @Test func theQueueCarriesAnEditorContextAndAShellWhenGiven() async throws {
    let queued = #"{"type":"queued","req":"REQ","session":"s1","id":"q7"}"#
    let transport = Recording(answer: queued)
    let client = HarnessClient(transport: transport, deliver: { _ in })
    let context = #"{"file":"a.swift","line":3}"#

    #expect(value(await client.queue(session: "s1", text: "hi")) == "q7")
    #expect(value(await client.queue(session: "s1", text: "hi", editorContext: context)) == "q7")
    #expect(value(await client.queue(session: "s1", text: "ls", shell: "zsh")) == "q7")
    #expect(
      value(await client.queue(session: "s1", text: "ls", editorContext: context, shell: "zsh"))
        == "q7")

    let sent = transport.lines.map(object)
    try #require(sent.count == 4)
    for item in sent {
      #expect(item["type"] as? String == "queue")
      #expect(item["session"] as? String == "s1")
    }
    #expect(sent[0]["editor_context"] == nil && sent[0]["shell"] == nil)
    #expect(sent[1]["editor_context"] as? [String: Any] != nil && sent[1]["shell"] == nil)
    #expect(sent[2]["editor_context"] == nil && sent[2]["shell"] as? String == "zsh")
    #expect(sent[3]["editor_context"] as? [String: Any] != nil && sent[3]["shell"] as? String == "zsh")
    #expect(sent[3]["text"] as? String == "ls")
  }

  @Test func theQueueAppendsWhenAsked() async throws {
    let transport = Recording(
      answer: #"{"type":"queued","req":"REQ","session":"s1","id":"q3"}"#)
    let client = HarnessClient(transport: transport, deliver: { _ in })

    #expect(value(await client.queue(session: "s1", text: "and tabs", append: true)) == "q3")
    #expect(value(await client.queue(session: "s1", text: "and tabs")) == "q3")

    let sent = transport.lines.map(object)
    try #require(sent.count == 2)
    #expect(sent[0]["append"] as? Bool == true)
    #expect(sent[1]["append"] == nil)
  }

  @Test func aRefusedQueueWithContextIsAFailure() async {
    #expect(
      failure(
        await client(#"{"type":"error","req":"REQ","session":"s1","message":"no such session"}"#)
          .queue(session: "s1", text: "hi", editorContext: "{}", shell: "bash"))
        == HarnessCallFailure(message: "no such session"))
    #expect(
      failure(
        await client(#"{"type":"unqueued","req":"REQ","session":"s1","id":"q7"}"#)
          .queue(session: "s1", text: "hi", shell: "bash"))
        == HarnessCallFailure(message: "unexpected answer to queue"))
  }

  @Test func theQueueAndTheLabelAreTyped() async {
    #expect(
      value(
        await client(#"{"type":"queued","req":"REQ","session":"s1","id":"q7"}"#)
          .queue(session: "s1", text: "hi")) == "q7")
    #expect(
      failure(
        await client(#"{"type":"unqueued","req":"REQ","session":"s1","id":"q7"}"#)
          .unqueue(session: "s1", id: "q7")) == nil)
    #expect(
      value(
        await client(#"{"type":"labelled","req":"REQ","session":"s1","paused":true}"#)
          .label(session: "s1", paused: true)) == true)
    #expect(
      failure(
        await client(#"{"type":"pausing","req":"REQ","session":"s1"}"#).pause(session: "s1"))
        == nil)
    #expect(
      failure(
        await client(#"{"type":"error","req":"REQ","message":"not idle"}"#).pause(session: "s1"))
        == HarnessCallFailure(message: "not idle"))
  }
}
