import Foundation
import MacroHarness
import Testing

/// `new-agent-from-copy` (fx-microprotocol 8.7.0, `docs/agent-packages.md`): the request, the
/// `new-agent-made` answer, the refusals and the feature gate, as in mitp's fixture
/// `agent-packages.jsonl`.
struct NewAgentFromCopyTests {
  private static let hello =
    #"{"type":"hello","protocol":1,"version":"1.180.0","kinds":["agent"],"root":"/r","client":1,"features":["agent-packages","new-agent-from-copy"]}"#
  private static let helloWithout =
    #"{"type":"hello","protocol":1,"version":"1.170.0","kinds":["agent"],"root":"/r","client":1,"features":["agent-packages","attach-agent"]}"#

  private func client(hello: String = hello, answer text: String) -> HarnessClient {
    let transport = DecideTests.Answering { req in
      HarnessMessage(line: text.replacingOccurrences(of: "REQ", with: req)).map { .reply($0) }
        ?? .failed("unreadable")
    }
    let client = HarnessClient(transport: transport, deliver: { _ in })
    client.receive(line: hello)
    return client
  }

  @Test func theRequestIsWrittenAboutAMicrospace() throws {
    let request = HarnessRequest.newAgentFromCopy(location: "ms", path: "docs/Untitled.agent")
    let written = try JSONSerialization.jsonObject(
      with: Data(request.wireLine(req: "r8").utf8)) as? NSDictionary
    let expected = try JSONSerialization.jsonObject(
      with: Data(
        #"{"type":"new-agent-from-copy","location":"ms","path":"docs/Untitled.agent","req":"r8"}"#
          .utf8)) as? NSDictionary
    #expect(written == expected)
    #expect(request.session == nil)
  }

  @Test func theAnswerCarriesTheNewStampOrNone() {
    let made = HarnessMessage(
      line:
        #"{"type":"new-agent-made","location":"ms","path":"docs/Untitled.agent","req":"r8","conversation":"2026-12-02-170000+0800"}"#
    )
    #expect(
      made
        == .newAgentMade(
          req: "r8", location: "ms", path: "docs/Untitled.agent",
          conversation: "2026-12-02-170000+0800"))
    #expect(made?.req == "r8")
    #expect(made?.session == nil)
    #expect(
      HarnessMessage(line: #"{"type":"new-agent-made","req":"r8"}"#)
        == .newAgentMade(req: "r8", location: nil, path: nil, conversation: nil))
  }

  @Test func theCallGivesTheStampWhenSaid() async {
    let named = await client(
      answer: #"{"type":"new-agent-made","req":"REQ","conversation":"s9"}"#
    ).newAgentFromCopy(location: "ms", path: "docs/Untitled.agent")
    #expect(named == .success("s9"))
    let unnamed = await client(answer: #"{"type":"new-agent-made","req":"REQ"}"#)
      .newAgentFromCopy(location: "ms", path: "docs/Untitled.agent")
    #expect(unnamed == .success(nil))
  }

  @Test func aRefusalKeepsItsReason() async {
    for reason in ["held-elsewhere", "not-found"] {
      let result = await client(
        answer: #"{"type":"error","req":"REQ","message":"no","reason":"\#(reason)"}"#
      ).newAgentFromCopy(location: "ms", path: "x")
      #expect(result == .failure(HarnessCallFailure(message: "no", reason: reason)))
    }
  }

  @Test func itIsNotSentWithoutTheFeature() async {
    let plain = client(
      hello: Self.helloWithout, answer: #"{"type":"new-agent-made","req":"REQ"}"#)
    #expect(!plain.canNewAgentFromCopy)
    guard case .failure = await plain.newAgentFromCopy(location: "ms", path: "x") else {
      Issue.record("new-agent-from-copy went out")
      return
    }
    #expect(client(answer: "{}").canNewAgentFromCopy)
  }
}
