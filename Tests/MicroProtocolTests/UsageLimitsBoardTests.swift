import Foundation
import MicroProtocol
import Testing

/// The usage-limits board a front end holds (code split D, piece 5).
@MainActor
struct UsageLimitsBoardTests {
  private func line(_ source: String, observed: Int, status: String = "allowed") -> String {
    #"{"type":"usage-limits","source":"\#(source)","observed_at":\#(observed),"status":"\#(status)"}"#
  }

  @Test func theNewestFiguresOfEachSourceAreKept() {
    let board = UsageLimitsBoard()
    #expect(board.receive(payload: line("b", observed: 10)))
    #expect(board.receive(payload: line("a", observed: 10)))
    #expect(board.receive(payload: line("b", observed: 20, status: "rejected")))
    #expect(board.newest.map(\.source) == ["a", "b"])
    #expect(board.limits["b"]?.observedAt == Date(timeIntervalSince1970: 20))
  }

  @Test func anOlderSetFromASlowerSessionNeverReplacesANewerOne() {
    let board = UsageLimitsBoard()
    board.receive(payload: line("a", observed: 20))
    #expect(!board.receive(payload: line("a", observed: 10)))
    #expect(board.limits["a"]?.observedAt == Date(timeIntervalSince1970: 20))
  }

  @Test func theSameFiguresAgainDoNotChangeTheBoard() {
    let board = UsageLimitsBoard()
    #expect(board.receive(payload: line("a", observed: 20)))
    #expect(!board.receive(payload: line("a", observed: 20)))
  }

  @Test func otherTextAndIncompleteFiguresAreIgnored() {
    let board = UsageLimitsBoard()
    #expect(!board.receive(payload: #"{"type":"assistant-text","text":"usage-limits"}"#))
    #expect(!board.receive(payload: #"{"type":"usage-limits","observed_at":5}"#))
    #expect(!board.receive(payload: "not json, usage-limits"))
    #expect(board.limits.isEmpty)
  }

  @Test func theNewestAcrossBoardsIsPerSource() {
    let one = UsageLimitsBoard()
    let two = UsageLimitsBoard()
    one.receive(payload: line("a", observed: 10))
    one.receive(payload: line("b", observed: 30))
    two.receive(payload: line("a", observed: 20))
    let newest = UsageLimitsBoard.newest(across: [one, two])
    #expect(newest.map(\.source) == ["a", "b"])
    #expect(newest.first?.observedAt == Date(timeIntervalSince1970: 20))
  }
}
