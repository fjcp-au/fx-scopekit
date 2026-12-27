import Foundation
import MacsShared
import Testing

/// The Restart confirmation both apps ask, from what the session is doing.
@Suite struct RestartQuestionTests {
  @Test func eachSituationAsksItsQuestion() throws {
    let approval = try #require(RestartQuestion.session("x", situation: .approval))
    #expect(approval.title == "\u{201C}x\u{201D} is waiting for approval.")
    #expect(approval.message.hasSuffix("its question will be asked again."))
    #expect(approval.confirmButton == "Restart")
    let waiting = try #require(RestartQuestion.session("x", situation: .waiting))
    #expect(waiting.title == "\u{201C}x\u{201D} is waiting for you.")
    let running = try #require(RestartQuestion.session("x", situation: .running))
    #expect(running.title == "\u{201C}x\u{201D} is still active.")
    #expect(running.message.hasPrefix("Restarting ends it now and a fresh agent resumes"))
    #expect(running.message.hasSuffix("anything Micah hasn't finished is lost."))
    #expect(RestartQuestion.session("x", situation: .ended) == nil, "ended: no question")
  }
}
