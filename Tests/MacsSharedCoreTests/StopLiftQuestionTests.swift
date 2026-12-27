import Foundation
import Testing

@testable import MacsSharedCore

/// The stop-lift warning both apps ask (082039); moved from FXMacroscope.
struct StopLiftQuestionTests {
  private let line = StopLiftQuestion.Line(agent: "arch/a", stopper: "arch/b", at: "08:11")

  @Test func oneAgentNamesTheStopperAndTime() {
    let question = StopLiftQuestion(verb: .start, lines: [line])
    #expect(question.title == "Start arch/a?")
    #expect(question.message == "arch/b stopped it at 08:11. Starting it lifts that stop.")
    #expect(question.confirmButton == "Start Anyway")
  }

  @Test func severalAgentsGetOneLineEach() {
    let question = StopLiftQuestion(verb: .wake, lines: [line, line])
    #expect(question.title == "Wake 2 stopped agents?")
    #expect(question.message.hasSuffix("Waking them lifts those stops."))
  }

  @Test func aStopWithNoTimeSaysSo() {
    #expect(StopLiftQuestion.Line(agent: "a", stopper: "b", at: nil).stopped == "b stopped it.")
  }

  @Test func timeShowsTheWeekdayOnAnotherDay() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 11 * 3600)!
    let day = { (d: Int) in
      calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: 8, minute: 11))!
    }
    #expect(StopLiftQuestion.time(day(22), now: day(22), calendar: calendar) == "08:11")
    #expect(StopLiftQuestion.time(day(21), now: day(22), calendar: calendar) == "Mon 08:11")
  }
}
