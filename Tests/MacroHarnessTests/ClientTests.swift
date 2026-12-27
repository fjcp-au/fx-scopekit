import Foundation
@testable import MacroHarness
import Testing

/// The client without a process: what it writes, how replies find their requests, and
/// what happens once the transport has gone.
struct ClientTests {
  /// Collects what the client writes and delivers.
  final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _written: [String] = []
    private var _delivered: [HarnessMessage] = []
    var written: [String] { lock.withLock { _written } }
    var delivered: [HarnessMessage] { lock.withLock { _delivered } }
    func write(_ line: String) { lock.withLock { _written.append(line) } }
    func deliver(_ message: HarnessMessage) { lock.withLock { _delivered.append(message) } }
  }

  final class Box<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: T
    init(_ value: T) { _value = value }
    var value: T {
      get { lock.withLock { _value } }
      set { lock.withLock { _value = newValue } }
    }
  }

  private func client() -> (HarnessClient, Recorder) {
    let recorder = Recorder()
    let client = HarnessClient(write: recorder.write, deliver: recorder.deliver)
    return (client, recorder)
  }

  @Test func repliesGoToTheirRequestsAndTheRestIsDelivered() {
    let (client, recorder) = client()
    let got = Box<[HarnessMessage]>([])
    let req = client.send(.start(kind: "agent", location: "ms")) { got.value.append($0) }
    #expect(recorder.written == [HarnessRequest.start(kind: "agent", location: "ms").wireLine(req: req)])
    client.receive(
      line: #"{"type":"hello","protocol":1,"version":"0.2.0","kinds":["agent"],"root":"/r","client":1,"host":{"id":"m1","name":"mac"}}"#
    )
    client.receive(line: #"{"type":"started","req":"\#(req)","session":"s1","kind":"agent","location":"ms"}"#)
    client.receive(line: #"{"type":"session-started","session":"s1","kind":"agent","location":"ms"}"#)
    client.receive(line: #"{"type":"pong","req":"someone-else"}"#)
    #expect(got.value == [.started(req: req, session: "s1", kind: "agent", location: "ms")])
    #expect(
      recorder.delivered == [
        .hello(protocolVersion: 1, version: "0.2.0", kinds: ["agent"], root: "/r", client: 1),
        .sessionStarted(session: "s1", kind: "agent", location: "ms", summary: nil),
        .pong(req: "someone-else"),
      ])
    #expect(client.root == "/r")
    #expect(client.hello.map(HarnessClient.speaks) == true)
    #expect(client.helloInfo == HarnessHelloInfo(host: .init(id: "m1", name: "mac")))
  }

  @Test func eachRequestHasItsOwnReq() {
    let (client, recorder) = client()
    let a = client.send(.ping)
    let b = client.send(.list)
    let c = client.sendInput(session: "s1", payload: #"{"type":"line","text":"x"}"#)
    #expect(Set([a, b, c]).count == 3)
    #expect(recorder.written.count == 3)
  }

  @Test func anErrorReplyGoesToItsRequestToo() {
    let (client, _) = client()
    let got = Box<HarnessMessage?>(nil)
    let req = client.send(.attach(session: "s9")) { got.value = $0 }
    client.receive(line: #"{"type":"error","req":"\#(req)","session":"s9","message":"no session s9"}"#)
    #expect(got.value == .error(req: req, session: "s9", message: "no session s9"))
  }

  @Test func aRefusedInputSaysWhy() {
    let (client, recorder) = client()
    let refused = Box<String?>(nil)
    let req = client.sendInput(session: "s1", payload: #"{"type":"line","text":"hi"}"#) {
      refused.value = $0
    }
    client.receive(
      line: #"{"type":"error","req":"\#(req)","session":"s1","message":"the `prompt` gate was already answered"}"#)
    #expect(refused.value == "the `prompt` gate was already answered")
    #expect(recorder.delivered.isEmpty)
  }

  @Test func oldInputsAgeOut() {
    let (client, recorder) = client()
    let refused = Box(0)
    let first = client.sendInput(session: "s1", payload: "{}") { _ in refused.value += 1 }
    for _ in 0..<HarnessClient.rememberedInputs {
      client.sendInput(session: "s1", payload: "{}") { _ in refused.value += 1 }
    }
    client.receive(.error(req: first, session: "s1", message: "late"))
    #expect(refused.value == 0, "forgotten: delivered instead")
    #expect(recorder.delivered == [.error(req: first, session: "s1", message: "late")])
  }

  @Test func whenTheTransportGoesWaitingRequestsFail() {
    let (client, recorder) = client()
    let got = Box<[HarnessMessage]>([])
    let a = client.send(.ping) { got.value.append($0) }
    client.transportClosed()
    #expect(got.value == [.error(req: a, session: nil, message: HarnessClient.goneMessage)])
    let b = client.send(.stop(session: "s1")) { got.value.append($0) }
    #expect(got.value.last == .error(req: b, session: "s1", message: HarnessClient.goneMessage))
    let refused = Box<String?>(nil)
    client.sendInput(session: "s1", payload: "{}") { refused.value = $0 }
    #expect(refused.value == HarnessClient.goneMessage)
    #expect(recorder.written.count == 1, "nothing written once closed")
  }

  @Test func anotherProtocolIsNotSpoken() {
    #expect(!HarnessClient.speaks(.hello(protocolVersion: 2, version: "9", kinds: [], root: "/", client: 1)))
    #expect(!HarnessClient.speaks(.pong(req: nil)))
  }

  @Test func theAsyncRequestWaitsForItsReply() async {
    let (client, recorder) = client()
    async let reply = client.request(.ping)
    while recorder.written.isEmpty { await Task.yield() }
    let written = recorder.written[0]
    let object = try? JSONSerialization.jsonObject(with: Data(written.utf8)) as? [String: Any]
    let token = object?["req"] as? String
    #expect(token != nil)
    client.receive(.pong(req: token))
    #expect(await reply == .pong(req: token))
  }

  // MARK: A request-response transport (HTTP's shape)

  /// A transport that answers each request on its own, as `POST /v1/request` does: the
  /// test answers through `answers`.
  final class Answering: HarnessTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _sent: [(line: String, req: String, answer: @Sendable (HarnessTransportAnswer) -> Void)] = []
    var sent: [(line: String, req: String, answer: @Sendable (HarnessTransportAnswer) -> Void)] {
      lock.withLock { _sent }
    }

    func send(
      line: String, req: String, answer: @escaping @Sendable (HarnessTransportAnswer) -> Void
    ) {
      lock.withLock { _sent.append((line, req, answer)) }
    }
  }

  @Test func aResponsesReplyGoesToItsRequestWhateverItsReq() throws {
    let transport = Answering()
    let recorder = Recorder()
    let client = HarnessClient(transport: transport, deliver: recorder.deliver)
    let got = Box<[HarnessMessage]>([])
    client.send(.share(port: 8123, token: "t")) { got.value.append($0) }
    client.send(.list) { got.value.append($0) }
    let sent = transport.sent
    #expect(sent.count == 2)
    #expect(sent[0].line.contains(#""req":"\#(sent[0].req)""#))
    sent[0].answer(.reply(.shared(req: sent[0].req, port: 8123)))
    // An HTTP 401's body: an error with no req, still the request's.
    sent[1].answer(.reply(.error(req: nil, session: nil, message: "unauthorised")))
    #expect(got.value == [.shared(req: sent[0].req, port: 8123), .error(req: nil, session: nil, message: "unauthorised")])
    #expect(recorder.delivered.isEmpty)
  }

  @Test func aFailedRequestGetsAnError() {
    let transport = Answering()
    let client = HarnessClient(transport: transport, deliver: { _ in })
    let got = Box<HarnessMessage?>(nil)
    client.send(.stop(session: "s1")) { got.value = $0 }
    let req = transport.sent[0].req
    transport.sent[0].answer(.failed("the network connection was lost"))
    #expect(got.value == .error(req: req, session: "s1", message: "the network connection was lost"))
  }

  @Test func anAcceptedInputLetsItsRefusalGo() {
    let transport = Answering()
    let recorder = Recorder()
    let client = HarnessClient(transport: transport, deliver: recorder.deliver)
    let refused = Box<[String]>([])
    client.sendInput(session: "s1", payload: "{}") { refused.value.append($0) }
    client.sendInput(session: "s1", payload: "{}") { refused.value.append($0) }
    let (first, second) = (transport.sent[0], transport.sent[1])
    first.answer(.accepted)
    second.answer(.reply(.error(req: second.req, session: "s1", message: "not at a prompt")))
    #expect(refused.value == ["not at a prompt"])
    // A late error for the accepted one has no refusal to reach: it's delivered.
    client.receive(.error(req: first.req, session: "s1", message: "late"))
    #expect(refused.value == ["not at a prompt"])
    #expect(recorder.delivered == [.error(req: first.req, session: "s1", message: "late")])
  }
}
