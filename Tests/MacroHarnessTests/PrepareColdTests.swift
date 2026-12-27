import Foundation
import Testing

@testable import MacroHarness

/// `prepare-cold` from a client (133819; fx-microprotocol 8.35.0, `docs/prepare-cold.md`).
struct PrepareColdTests {
  private static let helloWith =
    #"{"type":"hello","protocol":1,"version":"1.142.0","kinds":["agent"],"root":"/r","client":1,"features":["prepare-cold"]}"#
  private static let helloWithout =
    #"{"type":"hello","protocol":1,"version":"1.141.0","kinds":["agent"],"root":"/r","client":1,"features":[]}"#

  private func client(hello: String?, written: ReminderCancelTests.Written = .init())
    -> HarnessClient
  {
    let transport = DecideTests.Answering { _ in
      written.increment()
      return .failed("no reply")
    }
    let client = HarnessClient(transport: transport, deliver: { _ in })
    if let hello { client.receive(line: hello) }
    return client
  }

  @Test func theRequestHasNoFieldsBeyondItsType() throws {
    let data = Data(HarnessRequest.prepareCold.wireLine(req: "r1").utf8)
    let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: String])
    #expect(object == ["type": "prepare-cold", "req": "r1"])
    #expect(HarnessRequest.prepareCold.session == nil)
  }

  @Test func theFeatureOffersTheAction() {
    #expect(HarnessFeature.prepareCold == "prepare-cold")
    #expect(client(hello: Self.helloWith).canPrepareCold)
    #expect(!client(hello: Self.helloWithout).canPrepareCold, "an older maha")
    #expect(!client(hello: nil).canPrepareCold, "before the hello")
  }

  @Test func askingSendsOneRequest() async throws {
    let written = ReminderCancelTests.Written()
    let client = client(hello: Self.helloWith, written: written)
    client.prepareCold()
    for _ in 0..<100 where written.count == 0 { try await Task.sleep(for: .milliseconds(20)) }
    #expect(written.count == 1)
  }

  @Test func progressDecodesAndNeedsBothCounts() throws {
    #expect(
      HarnessMessage(line: #"{"type":"prepare-cold-progress","done":3,"total":8}"#)
        == .prepareColdProgress(done: 3, total: 8))
    guard
      case .unknown = try #require(
        HarnessMessage(line: #"{"type":"prepare-cold-progress","done":3}"#))
    else {
      Issue.record("a frame without its total must be skipped")
      return
    }
  }

  @Test func theAnswerDecodesAndAnAbsentCountIsZero() throws {
    let line =
      #"{"type":"prepare-cold-answer","compacted":5,"skipped":{"cold":2,"small":1},"going":1}"#
    guard case .prepareColdAnswer(let answer) = try #require(HarnessMessage(line: line)) else {
      Issue.record("not an answer")
      return
    }
    #expect(answer.compacted == 5)
    #expect(answer.skipped == ["cold": 2, "small": 1])
    #expect(answer.skippedTotal == 3)
    #expect(answer.failed == 0 && answer.notAsked == 0)
    #expect(answer.going == 1 && answer.anyGoing)
  }

  @Test func anEmptyAnswerIsAllZero() throws {
    guard
      case .prepareColdAnswer(let answer) = try #require(
        HarnessMessage(line: #"{"type":"prepare-cold-answer","compacted":0,"skipped":{}}"#))
    else {
      Issue.record("not an answer")
      return
    }
    #expect(answer == PrepareColdAnswer())
    #expect(!answer.anyGoing)
  }

  @Test func theWordsForTheSheet() {
    #expect(HarnessMessage.prepareColdWords(done: 3, total: 8) == "Compacting 3 of 8 agents")
    #expect(HarnessMessage.prepareColdWords(done: 0, total: 1) == "Compacting 0 of 1 agent")
    #expect(HarnessMessage.prepareColdWords(done: 9, total: 8) == "Compacting 8 of 8 agents")
    #expect(HarnessMessage.prepareColdWords(done: 0, total: 0) == "")
  }
}
