import Foundation
import Testing

@testable import MacroHarness

/// Putting a client's watches back after a harness that didn't know it: which held
/// sessions the new harness's first list confirms, the attaches, and the whole way
/// through over the HTTP transport (a harness restarted and `retarget`ed to).
struct ReattachTests {
  /// A transport that answers each request from its line, and keeps the lines.
  final class Scripted: HarnessTransport, @unchecked Sendable {
    private let lines = Locked<[String]>([])
    private let answer: @Sendable (_ req: String, _ object: [String: Any]) -> String

    init(_ answer: @escaping @Sendable (_ req: String, _ object: [String: Any]) -> String) {
      self.answer = answer
    }

    var sent: [String] { lines.current }

    func send(
      line: String, req: String, answer done: @escaping @Sendable (HarnessTransportAnswer) -> Void
    ) {
      lines.withLock { $0.append(line) }
      let object = FakeHarness.request(line).object
      if let message = HarnessMessage(line: answer(req, object)) {
        done(.reply(message))
      } else {
        done(.failed("unreadable"))
      }
    }
  }

  private func identity(_ kind: String = "agent", _ location: String = "ms", conversation: String? = nil)
    -> HarnessSessionIdentity
  {
    HarnessSessionIdentity(kind: kind, location: location, conversation: conversation)
  }

  private func first(
    before: [HarnessSessionID: HarnessSessionIdentity], now: [HarnessSessionID: HarnessSessionIdentity],
    startedSince: Set<HarnessSessionID> = []
  ) -> HarnessFirstList {
    HarnessFirstList(before: before, now: now, startedSince: startedSince)
  }

  // MARK: The plan

  @Test func theListConfirmsWhatIsStillThereAndRefusesTheRest() {
    let list = first(
      before: ["s1": identity(), "s2": identity(), "s3": identity("agent", "ms")],
      now: ["s1": identity(), "s3": identity("terminal", "ms"), "s4": identity()])
    let plan = HarnessReattach.plan(held: ["s1", "s2", "s3", "s5"], first: list)
    #expect(plan.stay == ["s1"])
    #expect(plan.gone == ["s2", "s3", "s5"], "not listed, listed as another kind, never listed")
  }

  @Test func aSessionTheClientStartedSinceIsNeitherAttachedNorGone() {
    let list = first(before: [:], now: ["s1": identity()], startedSince: ["s7"])
    let plan = HarnessReattach.plan(held: ["s7", "s1"], first: list)
    #expect(plan.stay == ["s1"])
    #expect(plan.gone.isEmpty)
  }

  @Test func eachSessionIsPlannedOnceInTheOrderGiven() {
    let list = first(before: [:], now: ["s1": identity(), "s2": identity()])
    let plan = HarnessReattach.plan(held: ["s2", "s1", "s2", "s9", "s9"], first: list)
    #expect(plan.stay == ["s2", "s1"])
    #expect(plan.gone == ["s9"])
  }

  // MARK: The attaches

  private static func attached(_ req: String, _ session: String) -> String {
    #"{"type":"attached","req":"\#(req)","session":"\#(session)","kind":"agent","location":"ms"}"#
  }

  private static func refusal(_ req: String, _ session: String, _ message: String) -> String {
    #"{"type":"error","req":"\#(req)","session":"\#(session)","message":"\#(message)"}"#
  }

  @Test func theConfirmedSessionsAreAttachedAndTheOthersAreSaidToBeGone() async {
    let transport = Scripted { req, object in
      switch object["session"] as? String {
      case "s1": Self.attached(req, "s1")
      case "s2": Self.refusal(req, "s2", "already attached to s2")
      default: Self.refusal(req, "s4", "no such session")
      }
    }
    let client = HarnessClient(transport: transport) { _ in }
    let list = first(
      before: [:], now: ["s1": identity(), "s2": identity(), "s4": identity()])
    let outcome = HarnessListOutcome(listed: true, first: list)
    let result = await HarnessReattach.attach(
      held: ["s1", "s2", "s4", "s9"], after: outcome, with: client)
    #expect(result.attached == ["s1", "s2"], "already attached is no failure")
    #expect(result.gone == ["s9"])
    #expect(result.refused == ["s4": "no such session"])
    let asked = transport.sent.compactMap { FakeHarness.request($0).object["session"] as? String }
    #expect(asked == ["s1", "s2", "s4"], "the gone one isn't asked for")
  }

  @Test func nothingIsAttachedWhenNoFirstListSettled() async {
    let transport = Scripted { req, _ in Self.attached(req, "s1") }
    let client = HarnessClient(transport: transport) { _ in }
    let resumed = HarnessListOutcome(listed: true, first: nil)
    #expect(await HarnessReattach.attach(held: ["s1"], after: resumed, with: client) == HarnessReattachment())
    let failed = HarnessListOutcome(listed: false, first: nil)
    #expect(await HarnessReattach.attach(held: ["s1"], after: failed, with: client) == HarnessReattachment())
    #expect(transport.sent.isEmpty)
  }

  // MARK: A harness that restarted

  private static func sessions(_ req: String, _ ids: [String]) -> String {
    let items = ids.map { #"{"session":"\#($0)","kind":"agent","location":"ms","watchers":1}"# }
    return #"{"type":"sessions","req":"\#(req)","sessions":[\#(items.joined(separator: ","))]}"#
  }

  /// The pretend harness `ids` lists, attaching to any of them.
  private func harness(listing ids: [String], client: Int) -> FakeHarness {
    let fake = FakeHarness()
    fake.streams = [
      .init(status: 200, lines: [FakeHarness.clientLine(client, resumed: false)], stayOpen: true)
    ]
    fake.reply = { body in
      let (req, type, object) = FakeHarness.request(body)
      switch type {
      case "list":
        return .init(status: 200, lines: [Self.sessions(req, ids)])
      case "attach":
        let session = object["session"] as? String ?? ""
        return ids.contains(session)
          ? .init(status: 200, lines: [Self.attached(req, session)])
          : .init(status: 200, lines: [Self.refusal(req, session, "no such session")])
      default:
        return .init(status: 404)
      }
    }
    return fake
  }

  @MainActor
  @Test func aHarnessThatRestartedIsReattachedToWhatItStillLists() async {
    let before = harness(listing: ["s1", "s2"], client: 7)
    let after = harness(listing: ["s1", "s3"], client: 4)
    let transport = HTTPHarnessTransport(baseURL: before.baseURL, token: "tok", session: before.session)
    let client = HarnessClient(transport: transport) { _ in }
    let registry = HarnessSessionRegistry(client: { client })
    let lists = Locked<[Task<HarnessListOutcome, Never>]>([])
    let run = Task {
      await transport.run { event in
        guard case .opened(_, let resumed, _) = event else { return }
        Task { @MainActor in
          let list = registry.streamOpened(resumed: resumed)
          lists.withLock { $0.append(list) }
        }
      }
    }

    // The first harness: both sessions are listed, and held.
    #expect(await eventually { lists.current.count == 1 })
    let opening = await lists.current[0].value
    #expect(opening.listed)
    #expect(registry.sessions.map(\.session) == ["s1", "s2"])

    // It restarts: the same app is pointed at the new one, as a new client.
    transport.retarget(baseURL: after.baseURL, token: "fresh")
    #expect(await eventually { lists.current.count == 2 })
    let outcome = await lists.current[1].value
    let result = await HarnessReattach.attach(held: ["s1", "s2"], after: outcome, with: client)
    run.cancel()

    #expect(result == HarnessReattachment(attached: ["s1"], gone: ["s2"]))
    #expect(registry.sessions.map(\.session) == ["s1", "s3"])
    let attaches = after.seen.filter { $0.method == "POST" }.map { FakeHarness.request($0.body) }
    #expect(attaches.filter { $0.type == "attach" }.compactMap { $0.object["session"] as? String } == ["s1"])
    #expect(after.seen.filter { $0.method == "POST" }.allSatisfy { $0.query == "client=4" })
    #expect(after.seen.filter { $0.method == "POST" }.allSatisfy { $0.authorization == "Bearer fresh" })
    #expect(before.seen.filter { $0.method == "POST" }.allSatisfy { FakeHarness.request($0.body).type == "list" })
  }
}
