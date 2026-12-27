import Foundation
@testable import MacroHarness
import Testing

/// `decide`, and what its answers mean: the protocol's "Answering from the notification".
struct DecideTests {
  /// A transport that answers each request at once with `answer`.
  struct Answering: HarnessTransport {
    var answer: @Sendable (String) -> HarnessTransportAnswer
    func send(
      line: String, req: String, answer done: @escaping @Sendable (HarnessTransportAnswer) -> Void
    ) {
      done(answer(req))
    }
  }

  private func client(replying text: String?, failing: String? = nil) -> HarnessClient {
    let transport = Answering { req in
      if let failing { return .failed(failing) }
      let line = (text ?? "").replacingOccurrences(of: "REQ", with: req)
      return HarnessMessage(line: line).map { .reply($0) } ?? .failed("unreadable")
    }
    return HarnessClient(transport: transport, deliver: { _ in })
  }

  // MARK: The refusals

  @Test(arguments: [
    ("no session s3", HarnessDecideRefusal.sessionEnded),
    ("the approval 1794481363814 was already answered", .alreadyAnswered),
    ("the approval 1794481363814 is over: the session has asked again since", .askedAgain),
    ("no approval 1794481363814 in this session", .noSuchApproval),
    ("this session asks for no approvals", .noApprovals),
    ("something new", .other("something new")),
    ("", .other("")),
  ])
  func eachRefusalOfTheProtocolsTableIsRecognised(
    message: String, refusal: HarnessDecideRefusal
  ) {
    #expect(HarnessDecideRefusal(message: message) == refusal)
  }

  @Test func refusalsHaveWordsForAPerson() {
    #expect(HarnessDecideRefusal.sessionEnded.words == "The agent has stopped.")
    #expect(HarnessDecideRefusal.alreadyAnswered.words == "It was already answered.")
    #expect(
      HarnessDecideRefusal.askedAgain.words
        == "The agent has asked again since: see its newer notification.")
    #expect(HarnessDecideRefusal.noSuchApproval.words == "That approval isn't the agent's any more.")
    #expect(HarnessDecideRefusal.noApprovals.words == "That agent asks for no approvals.")
    #expect(HarnessDecideRefusal.other("odd").words == "odd")
    #expect(HarnessDecideRefusal.other("").words == "The harness refused it.")
  }

  // MARK: The outcome of a reply

  @Test func aReplyLineIsDecidedRefusedOrUnexpected() {
    let decided =
      #"{"type":"decided","req":"d","session":"s3","ask":"1794481363814","decision":"approve"}"#
    #expect(HarnessDecideOutcome(replyLine: decided) == .decided(.approve))
    #expect(
      HarnessDecideOutcome(
        replyLine: decided.replacingOccurrences(of: "approve", with: "deny")) == .decided(.deny))
    #expect(
      HarnessDecideOutcome(
        replyLine: #"{"type":"error","req":"d","session":"s3","message":"no session s3"}"#)
        == .refused(.sessionEnded))
    #expect(HarnessDecideOutcome(replyLine: #"{"type":"pong","req":"d"}"#) == .unexpected)
    #expect(HarnessDecideOutcome(replyLine: "not json") == .unexpected)
    #expect(HarnessDecideOutcome(replyLine: "") == .unexpected)
  }

  @Test func failureWordsSayWhyOnlyWhenItWasNotTaken() {
    #expect(HarnessDecideOutcome.decided(.approve).failureWords == nil)
    #expect(HarnessDecideOutcome.decided(.approve).isDecided)
    #expect(HarnessDecideOutcome.refused(.alreadyAnswered).failureWords == "It was already answered.")
    #expect(HarnessDecideOutcome.notReached("offline").failureWords == "offline")
    #expect(!HarnessDecideOutcome.notReached("offline").isDecided)
    #expect(HarnessDecideOutcome.unexpected.failureWords != nil)
  }

  // MARK: Through the client

  @Test func decideSendsTheRequestAndReadsTheAnswer() async {
    let sent = ClientTests.Recorder()
    let box = ClientTests.Box<HarnessClient?>(nil)
    let client = HarnessClient(
      write: { line in
        sent.write(line)
        let req = (try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])?["req"]
        if let req = req as? String {
          box.value?.receive(
            line:
              #"{"type":"decided","req":"\#(req)","session":"s3","ask":"77","decision":"deny"}"#)
        }
      },
      deliver: sent.deliver)
    box.value = client
    #expect(await client.decide(session: "s3", ask: "77", decision: .deny) == .decided(.deny))
    #expect(sent.written[0].contains(#""type":"decide""#))
    #expect(sent.written[0].contains(#""ask":"77""#))
    #expect(sent.written[0].contains(#""decision":"deny""#))
    #expect(sent.delivered.isEmpty)
  }

  @Test func aHarnessRefusalIsFinalAndAFailedConnectionIsNotReached() async {
    let refusing = client(
      replying: #"{"type":"error","req":"REQ","session":"s3","message":"the approval 77 was already answered"}"#)
    #expect(
      await refusing.decide(session: "s3", ask: "77", decision: .approve)
        == .refused(.alreadyAnswered))

    let down = client(replying: nil, failing: "The Internet connection appears to be offline.")
    #expect(
      await down.decide(session: "s3", ask: "77", decision: .approve)
        == .notReached("The Internet connection appears to be offline."))

    let odd = client(replying: #"{"type":"pong","req":"REQ"}"#)
    #expect(await odd.decide(session: "s3", ask: "77", decision: .approve) == .unexpected)
  }

  @Test func aClientWhoseTransportHasGoneIsNotReachedAtOnceOrWhileWaiting() async {
    let gone = HarnessClient(write: { _ in }, deliver: { _ in })
    gone.transportClosed()
    #expect(
      await gone.decide(session: "s3", ask: "77", decision: .approve)
        == .notReached(HarnessClient.goneMessage))

    let waiting = HarnessClient(write: { _ in }, deliver: { _ in })
    async let outcome = waiting.decide(session: "s3", ask: "77", decision: .approve)
    try? await Task.sleep(nanoseconds: 50_000_000)
    waiting.transportClosed()
    #expect(await outcome == .notReached(HarnessClient.goneMessage))
  }

  @Test func theNotReachedHandlerDoesNotSwallowOrLeakAnOrdinaryReply() async {
    // `send(_:reply:)` as before: a transport failure still comes as an `error`.
    let down = client(replying: nil, failing: "offline")
    let got = ClientTests.Box<[HarnessMessage]>([])
    down.send(.ping) { got.value.append($0) }
    #expect(got.value.count == 1)
    if case .error(_, _, let message, _) = got.value[0] { #expect(message == "offline") }
  }
}
