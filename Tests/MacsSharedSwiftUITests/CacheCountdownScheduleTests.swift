import MacsSharedCore
import SwiftUI
import Testing

@testable import MacsShared
@testable import MacsSharedSwiftUI

/// The countdown view's timeline: it ends at the expiry, so a cold countdown costs nothing.
struct CacheCountdownScheduleTests {
  let now = Date(timeIntervalSince1970: 1_000_000)

  private func entries(_ expiresAt: Date, from start: Date) -> [Date] {
    Array(CacheCountdownSchedule(expiresAt: expiresAt).entries(from: start, mode: .normal))
  }

  @Test func itStartsNowAndEndsAtTheExpiry() {
    let expiry = now.addingTimeInterval(90)
    let all = entries(expiry, from: now)
    #expect(all.first == now, "what is shown now")
    #expect(all.last == expiry.addingTimeInterval(CacheCountdown.tickLead), "the cold text")
    #expect(all.count > 2)
  }

  @Test func aColdCountdownHasOnlyItsOwnEntry() {
    let expiry = now.addingTimeInterval(-60)
    #expect(entries(expiry, from: now) == [now], "it draws once and never again")
  }

  @Test func aLaterExpiryRunsAgain() {
    let first = now.addingTimeInterval(30)
    let second = now.addingTimeInterval(3_600)
    let end = entries(first, from: now).last
    #expect(end.map { $0 < second } == true)
    let again = entries(second, from: end ?? now)
    #expect(again.count > 1, "a new turn's expiry has ticks of its own")
    #expect(again.last == second.addingTimeInterval(CacheCountdown.tickLead))
  }
}
