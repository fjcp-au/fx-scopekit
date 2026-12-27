import Foundation
import MacsSharedCore
import Testing

@testable import MicroProtocol

/// The Pacer row and pane's words (arch's `docs/2026-11-29-pacer-entity-design.md`), on states of
/// mitp's `docs/fixtures/pacing.jsonl`, in Melbourne time. Now is 08:00 MEL on Tue 1 Dec 2026
/// (1796072400); the 5-hour window resets at 1796083200 (11:00 MEL) and the weekly at 1796515200
/// (Sun 11:00 MEL).
struct PacerPaneTests {
  private let melbourne = TimeZone(identifier: "Australia/Melbourne")!
  private let reset = 1_796_083_200
  private let now = 1_796_072_400

  private func at(_ seconds: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(seconds)) }

  private func pacing(_ json: String) -> Pacing {
    let object = try? JSONSerialization.jsonObject(with: Data(json.utf8))
    return Pacing(object: object as? [String: Any] ?? [:])
  }

  private func limits() -> MicaUsageLimits {
    MicaUsageLimits(
      source: MicaUsageLimits.claudeSubscription, observedAt: at(now),
      windows: [
        .init(name: "five_hour", utilization: 0.62, resetsAt: at(reset)),
        .init(name: "seven_day", utilization: 0.84, resetsAt: at(1_796_515_200)),
      ])
  }

  private func pane(
    _ json: String?, accounts: ClaudeAccounts? = nil, held: [String] = []
  ) -> PacerPane {
    PacerPane(
      json.map(pacing), limits: limits(), accounts: accounts, currency: "USD", held: held,
      now: at(now), timeZone: melbourne)
  }

  private let onCourse = """
    {"policy":"finish","speed":"on-course","slots":4,"in_use":3,"reason":"window",\
    "limiting_window":"five_hour","windows":[{"name":"five_hour","target":0.9,"projected":0.87,\
    "resets_at":1796083200,"slots":4},{"name":"seven_day","target":0.9,"projected":0.61,\
    "resets_at":1796515200,"slots":7}],"observed_at":1796072400}
    """
  private let overridden = """
    {"policy":"finish","override":{"policy":"maximum","until":1796083200,"by":"felix"},\
    "speed":"maximum","slots":8,"in_use":5,"reason":"override",\
    "windows":[{"name":"five_hour","target":0.9,"resets_at":1796083200}],\
    "observed_at":1796072400}
    """
  private let stopped = """
    {"policy":"finish","speed":"stopped","slots":0,"in_use":2,"reason":"reserve",\
    "limiting_window":"five_hour","windows":[{"name":"five_hour","target":0.9,"projected":0.95,\
    "resets_at":1796083200,"slots":0}],"observed_at":1796080800}
    """
  private let economy = """
    {"policy":"economy","speed":"economy","slots":1,"in_use":0,"reason":"policy",\
    "observed_at":1796072400}
    """
  private let off = """
    {"policy":"off","speed":"on-course","slots":3,"in_use":1,"reason":"policy",\
    "observed_at":1796072400}
    """
  private let full = """
    {"policy":"finish","speed":"slowing","slots":2,"in_use":2,"reason":"reserve",\
    "limiting_window":"seven_day","windows":[{"name":"five_hour","target":0.9,"projected":0.7,\
    "resets_at":1796083200,"slots":5,"reason":"window"},{"name":"seven_day","target":0.9,\
    "projected":0.97,"resets_at":1796515200,"slots":2,"reason":"reserve"}],"max_slots":8,\
    "api_slots":3,"wanting":3,"reserve":0.1,"credit_per_day":5.0,"spent_today":1.25,\
    "observed_at":1796072400}
    """
  private let credit = """
    {"policy":"finish","speed":"stopped","slots":0,"in_use":1,"reason":"credit",\
    "windows":[{"name":"five_hour","reason":"credit"}],"max_slots":8,"wanting":0,\
    "credit_per_day":5.0,"spent_today":5.0,"observed_at":1796072400}
    """
  private let gaveWay = """
    {"policy":"maximum","speed":"slowing","slots":1,"in_use":1,"reason":"credit",\
    "limiting_window":"five_hour","windows":[{"name":"five_hour","target":0.9,\
    "resets_at":1796083200,"slots":1,"reason":"credit"}],"observed_at":1796072400}
    """
  private let gaveWayOverridden = """
    {"policy":"finish","override":{"policy":"maximum","until":1796083200,"by":"felix"},\
    "speed":"slowing","slots":1,"in_use":1,"reason":"credit","limiting_window":"five_hour",\
    "windows":[{"name":"five_hour","target":0.9,"resets_at":1796083200,"slots":1,\
    "reason":"credit"}],"observed_at":1796072400}
    """

  // MARK: The row

  @Test func theRowReadsSpeedAndSlotsInUse() {
    let row = pane(onCourse)
    #expect(row.rowText == "Pacer · On course · 3/4")
    #expect(!row.isGreyed)
    #expect(!row.isStopped)
    #expect(row.menuEnabled)
    #expect(pane(overridden).rowDetail == "Maximum · 5/8")
    #expect(pane(economy).rowDetail == "Economy · 0/1")
    #expect(pane(full).rowDetail == "Slowing · 2/2")
  }

  @Test func aStopIsTheWordAloneAndOrange() {
    let row = pane(stopped)
    #expect(row.rowDetail == "Stopped")
    #expect(row.isStopped)
    #expect(!row.isGreyed)
  }

  @Test func withNoCountInUseTheRowSaysHowManySlots() {
    let row = pane(#"{"policy":"finish","speed":"on-course","slots":6}"#)
    #expect(row.rowDetail == "On course · 6 slots")
    #expect(pane(#"{"speed":"on-course","slots":1}"#).rowDetail == "On course · 1 slot")
  }

  @Test func policyOffReadsOffAndIsNotGreyed() {
    let row = pane(off)
    #expect(row.rowText == "Pacer · Off")
    #expect(!row.isGreyed)
    #expect(row.headline == "On course: pacer off")
  }

  @Test func anOverrideToOffReadsOffToo() {
    let row = pane(
      #"{"policy":"finish","override":{"policy":"off"},"speed":"on-course","slots":3,"reason":"policy"}"#
    )
    #expect(row.rowDetail == "Off")
  }

  @Test func beforeTheFirstEventTheRowIsADashAndGreyed() {
    let row = pane(nil)
    #expect(row.state == .noFigures)
    #expect(row.rowText == "Pacer · \u{2014}")
    #expect(row.isGreyed)
    #expect(!row.isStopped)
    #expect(!row.menuEnabled)
    #expect(row.emptyText == "No figures yet")
    #expect(row.headline == nil)
    #expect(row.sections.isEmpty)
  }

  @Test func anEventWithNoKnownSpeedIsADashAndNeverStopped() {
    for json in [#"{"slots":0}"#, #"{"policy":"finish","speed":"warp","slots":0}"#] {
      let row = pane(json)
      #expect(row.rowDetail == "\u{2014}")
      #expect(row.isGreyed)
      #expect(!row.isStopped)
      #expect(row.headline == nil)
    }
  }

  // MARK: The headline and the give-way note

  @Test func theHeadlineNamesSpeedAndReason() {
    #expect(pane(onCourse).headline == "On course: 5-hour 62%, about 87% by 11:00 MEL")
    #expect(pane(full).headline == "Slowing: Weekly reserve reached (90%)")
    #expect(pane(overridden).headline == "Maximum: by override")
    #expect(pane(economy).headline == "Economy: by policy")
    #expect(
      pane(#"{"speed":"slowing","slots":2,"reason":"learning"}"#).headline
        == "Slowing: learning the rate")
    #expect(
      pane(#"{"speed":"on-course","slots":3,"reason":"api"}"#).headline
        == "On course: no usage figures")
  }

  @Test func aStopSaysUntilWhen() {
    #expect(
      pane(stopped).headline == "Stopped: 5-hour reserve reached (90%), until 11:00 MEL")
    #expect(pane(credit).headline == "Stopped: Limit reached, no credit today")
  }

  private let windowStop = """
    {"policy":"finish","speed":"stopped","slots":0,"reason":"window",\
    "limiting_window":"five_hour","windows":[{"name":"five_hour","target":0.9,"projected":1.0,\
    "resets_at":1796083200,"slots":0}]}
    """

  @Test func aStopOnAWindowNamesTheResetOnce() {
    #expect(pane(windowStop).headline == "Stopped: 5-hour 62%, until 11:00 MEL")
    let maximum = windowStop.replacingOccurrences(of: "\"finish\"", with: "\"maximum\"")
    #expect(pane(maximum).giveWayNote == "Maximum gives way: 5-hour 62%, until 11:00 MEL")
  }

  @Test func aStopWinsOverOffInTheRow() {
    let off = windowStop.replacingOccurrences(of: "\"finish\"", with: "\"off\"")
    let row = pane(off)
    #expect(row.rowDetail == "Stopped")
    #expect(row.rowText == "Pacer · Stopped")
    #expect(row.isStopped)
    #expect(!row.isGreyed)
    #expect(row.giveWayNote == nil)
  }

  @Test func theCreditFiguresUseTheCurrencysExponent() {
    let json = #"{"policy":"finish","speed":"on-course","slots":2,"credit_per_day":500,"spent_today":120}"#
    let yen = PacerPane(
      pacing(json), currency: "JPY", exponent: 0, now: at(now), timeZone: melbourne)
    #expect(yen.reserveRows.map(\.value) == ["JPY 500", "JPY 120"])
  }

  @Test func aSlotOnCreditIsNotAStop() {
    let row = pane(gaveWay)
    #expect(row.headline == "Slowing: 5-hour limit reached, 1 slot on today's credit")
    #expect(!row.isStopped)
  }

  @Test func aWindowWithDaysToGoSaysDaysLeft() {
    let json = """
      {"speed":"slowing","slots":2,"reason":"window","limiting_window":"seven_day",\
      "windows":[{"name":"seven_day","target":0.9,"resets_at":1796515200}]}
      """
    #expect(pane(json).headline == "Slowing: Weekly 84%, 5 days left")
  }

  @Test func maximumGivingWayToAWindowSaysSo() {
    #expect(
      pane(gaveWay).giveWayNote
        == "Maximum gives way: 5-hour limit reached, 1 slot on today's credit, until 11:00 MEL")
  }

  @Test func theNoteNamesAnOverrideAndWhoSetIt() {
    let row = pane(gaveWayOverridden)
    #expect(
      row.giveWayNote
        == "Maximum (override, you) gives way: 5-hour limit reached, 1 slot on today's credit, until 11:00 MEL"
    )
    #expect(row.overrideNote == "Override: Maximum, you, until 11:00 MEL, 3 h left")
  }

  @Test func economyGivesWayToo() {
    let json = """
      {"policy":"economy","speed":"stopped","slots":0,"reason":"reserve",\
      "limiting_window":"five_hour","windows":[{"name":"five_hour","target":0.9,\
      "resets_at":1796083200,"slots":0}]}
      """
    #expect(
      pane(json).giveWayNote == "Economy gives way: 5-hour reserve reached (90%), until 11:00 MEL")
  }

  @Test func noNoteWhenThePolicysOwnSpeedHolds() {
    #expect(pane(overridden).giveWayNote == nil)
    #expect(pane(economy).giveWayNote == nil)
    #expect(pane(onCourse).giveWayNote == nil, "Finish never gives way")
    #expect(pane(stopped).giveWayNote == nil)
    #expect(pane(off).giveWayNote == nil)
  }

  @Test func noOverrideNoteWithoutOne() {
    #expect(pane(onCourse).overrideNote == nil)
  }

  // MARK: The sections

  @Test func theSlotsSectionListsWhatIsKnown() {
    #expect(
      pane(full).slotRows == [
        .init(label: "Slots", value: "2"), .init(label: "In use", value: "2"),
        .init(label: "Waiting", value: "3"), .init(label: "Most at once", value: "8"),
        .init(label: "API provider", value: "3"),
      ])
    #expect(
      pane(onCourse).slotRows == [
        .init(label: "Slots", value: "4"), .init(label: "In use", value: "3"),
      ])
  }

  @Test func theHeldAgentsAreKeptInTheirOrder() {
    let row = pane(onCourse, held: ["arch/comms", "scki/engineer"])
    #expect(row.heldAgents == ["arch/comms", "scki/engineer"])
    #expect(row.sections.contains(.slots))
  }

  @Test func theWindowsTableHasARowPerWindow() {
    let rows = pane(full).windowRows
    #expect(rows.count == 2)
    #expect(
      rows[0]
        == .init(
          name: "five_hour", label: "5-hour", used: "62%", target: "90%", projected: "70%",
          resets: "11:00 MEL", slots: "5", reason: "Its figures", isLimiting: false))
    #expect(
      rows[1]
        == .init(
          name: "seven_day", label: "Weekly", used: "84%", target: "90%", projected: "97%",
          resets: "Sun 11:00 MEL", slots: "2", reason: "Reserve reached", isLimiting: true))
  }

  @Test func aFigureRejectedAsAWholeHasARowOfItsOwn() {
    let rows = pane(credit).windowRows
    #expect(rows.count == 1)
    #expect(
      rows[0]
        == .init(
          name: "five_hour", label: "5-hour", used: "62%", target: "\u{2014}",
          projected: "\u{2014}", resets: "11:00 MEL", slots: "\u{2014}",
          reason: "Limit reached, credit rule", isLimiting: false))
  }

  @Test func aWindowThatHasResetShowsNoUsedShare() {
    let later = PacerPane(
      pacing(onCourse), limits: limits(), now: at(reset + 60), timeZone: melbourne)
    #expect(later.windowRows[0].used == "\u{2014}")
    #expect(later.windowRows[1].used == "84%")
  }

  @Test func theReserveSectionHasTheShareAndTheCredit() {
    #expect(
      pane(full).reserveRows == [
        .init(label: "Kept back", value: "10%"), .init(label: "Credit per day", value: "US$5.00"),
        .init(label: "Spent today", value: "US$1.25"),
      ])
    #expect(pane(onCourse).reserveRows.isEmpty)
  }

  @Test func creditWithNoCurrencyIsAPlainAmount() {
    let row = PacerPane(
      pacing(full), limits: limits(), currency: nil, now: at(now), timeZone: melbourne)
    #expect(row.reserveRows.last == .init(label: "Spent today", value: "1.25"))
  }

  @Test func theSectionsShowOnlyWhatHasContent() {
    #expect(pane(full).sections == [.slots, .windows, .reserve])
    #expect(pane(economy).sections == [.slots])
    #expect(pane(onCourse).sections == [.slots, .windows])
  }

  // MARK: The accounts

  private func accounts() -> ClaudeAccounts {
    func usage(_ names: [String], observed: Int) -> MicaUsageLimits {
      MicaUsageLimits(
        source: MicaUsageLimits.claudeSubscription, observedAt: at(observed),
        windows: names.map { .init(name: $0, utilization: 0.24, resetsAt: at(reset)) })
    }
    return ClaudeAccounts(accounts: [
      .init(
        name: "work", active: true,
        usage: usage(["five_hour", "seven_day"], observed: now - 9 * 3_600)),
      .init(name: "default", usage: usage(["seven_day"], observed: now - 30 * 60)),
      .init(name: "spare"),
    ])
  }

  @Test func theAccountsShowAgeAndTheActiveOne() {
    let rows = pane(full, accounts: accounts()).accountRows
    #expect(rows.map(\.name) == ["work", "default", "spare"])
    #expect(rows.map(\.isActive) == [true, false, false])
    #expect(rows[0].age == "9 h old")
    #expect(rows[0].note == nil)
    #expect(rows[0].windows.map(\.label) == ["5-hour", "Weekly"])
    #expect(rows[1].age == "30 min old")
    #expect(rows[1].note == "Weekly only")
    #expect(rows[1].windows.map(\.label) == ["Weekly"])
    #expect(rows[2].age == nil)
    #expect(rows[2].note == "No figures")
    #expect(rows[2].windows.isEmpty)
    #expect(pane(full, accounts: accounts()).sections == [.slots, .windows, .reserve, .accounts])
  }

  @Test func theBaseAccountShowsAsAnthropic1AndKeepsItsStoredName() {
    let rows = pane(full, accounts: accounts()).accountRows
    #expect(rows.map(\.shown) == ["work", "anthropic1", "spare"])
    #expect(rows.map(\.name) == ["work", "default", "spare"])
  }

  @Test func theWiresShownNameWinsAndIsDisplayCleaned() {
    let line = """
      {"type":"claude-accounts","accounts":[{"name":"default","shown":"anthropic1"},\
      {"name":"x","shown":"ex\\u0007tra"},{"name":"default"}]}
      """
    let decoded = ClaudeAccounts(line: line)?.accounts
    #expect(decoded?.map(\.shown) == ["anthropic1", "extra", "anthropic1"])
    #expect(decoded?.map(\.name) == ["default", "x", "default"])
  }

  // MARK: The menu

  @Test func theMenuIsThePaceMenuOfTheState() {
    let row = pane(overridden)
    #expect(row.menu == PaceMenu(pacing(overridden)))
    #expect(row.menu.back != nil)
    #expect(pane(onCourse).menu.back == nil)
  }

  // MARK: Spans

  @Test func timeLeftIsShort() {
    #expect(PacerPane.timeLeft(-5) == "ending now")
    #expect(PacerPane.timeLeft(20) == "1 min")
    #expect(PacerPane.timeLeft(12 * 60) == "12 min")
    #expect(PacerPane.timeLeft(80 * 60) == "1 h 20 min")
    #expect(PacerPane.timeLeft(3 * 3_600) == "3 h")
    #expect(PacerPane.timeLeft(2 * 86_400 + 3 * 3_600) == "2 d 3 h")
    #expect(PacerPane.timeLeft(2 * 86_400) == "2 d")
  }

  @Test func ageIsShort() {
    let base = at(now)
    #expect(PacerPane.age(of: base, now: base) == "just now")
    #expect(PacerPane.age(of: base.addingTimeInterval(60), now: base) == "just now", "the future")
    #expect(PacerPane.age(of: base.addingTimeInterval(-59), now: base) == "just now")
    #expect(PacerPane.age(of: base.addingTimeInterval(-120), now: base) == "2 min old")
    #expect(PacerPane.age(of: base.addingTimeInterval(-9 * 3_600), now: base) == "9 h old")
    #expect(PacerPane.age(of: base.addingTimeInterval(-3 * 86_400), now: base) == "3 d old")
  }
}
