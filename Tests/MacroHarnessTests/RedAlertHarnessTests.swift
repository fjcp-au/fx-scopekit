import Foundation
import MacroHarness
import MacsSharedCore
import Testing

/// The hub's `red-alert` broadcast and `red-alert-answer` (item 093438), and the banner's state.
struct RedAlertHarnessTests {
  private let on =
    #"{"type":"red-alert","alert":{"topic":"builds stuck","started":"2026-12-22T20:05:00+11:00","by":"felix","builds":2,"held":["maha/a","b/y","c/z"]}}"#

  @Test func theBroadcastDecodesWithItsFields() {
    guard case .redAlert(let alert?)? = HarnessMessage(line: on) else {
      Issue.record("not a red-alert")
      return
    }
    #expect(alert.topic == "builds stuck" && alert.by == "felix")
    #expect(alert.builds == 2 && alert.held.count == 3)
    #expect(alert.startedText(in: TimeZone(identifier: "Australia/Sydney")!) == "20:05")
    let sydney = TimeZone(identifier: "Australia/Sydney")!
    let perth = TimeZone(identifier: "Australia/Perth")!
    #expect(alert.bannerDetail(in: sydney) == "since 20:05 Sydney, 3 agents held")
    #expect(alert.bannerDetail(in: perth) == "since 17:05 Perth, 3 agents held")
  }

  @Test func aNullOrMissingAlertMeansNone() {
    for text in [#"{"type":"red-alert","alert":null}"#, #"{"type":"red-alert"}"#] {
      guard case .redAlert(let alert)? = HarnessMessage(line: text) else {
        Issue.record("not a red-alert: \(text)")
        continue
      }
      #expect(alert == nil)
    }
  }

  @Test func anOlderHubWithoutTheNewFieldsStillDecodes() {
    let text = #"{"type":"red-alert","alert":{"topic":"t","started":"2026-12-22T20:05:00+11:00"}}"#
    guard case .redAlert(let alert?)? = HarnessMessage(line: text) else {
      Issue.record("not a red-alert")
      return
    }
    #expect(alert.held.isEmpty && alert.by == nil && alert.builds == nil)
  }

  @Test func aGarbledAlertReadsAsOff() {
    let text = #"{"type":"red-alert","alert":{"topic":"t"}}"#
    guard case .redAlert(let alert)? = HarnessMessage(line: text) else {
      Issue.record("not a red-alert")
      return
    }
    #expect(alert == nil)
  }

  @Test func aBooleanIsNotTheBuildLimit() {
    let text = #"{"type":"red-alert","alert":{"topic":"t","started":"s","builds":true}}"#
    guard case .redAlert(let alert?)? = HarnessMessage(line: text) else {
      Issue.record("not a red-alert")
      return
    }
    #expect(alert.builds == nil)
  }

  @Test func anEmptyStartLeavesOutTheSince() {
    #expect(RedAlert(topic: "t", started: "", held: ["a/x", "b/y"]).bannerDetail == "2 agents held")
  }

  @Test func anUnreadableStartLeavesOutTheSince() {
    #expect(RedAlert(topic: "t", started: "soon", held: []).bannerDetail == "0 agents held")
  }

  @Test func theAnswerDecodesWithItsRequest() {
    let text = #"{"type":"red-alert-answer","req":"r1","ok":true,"detail":"3 let go"}"#
    guard case .redAlertAnswer(let req, let ok, let detail)? = HarnessMessage(line: text) else {
      Issue.record("not an answer")
      return
    }
    #expect(req == "r1" && ok && detail == "3 let go")
    #expect(HarnessMessage(line: text)?.req == "r1")
  }

  @Test func theBroadcastBelongsToNoSession() {
    #expect(HarnessMessage(line: on)?.session == nil)
  }

  @Test func theButtonsWaitOneAtATimeUntilAnswered() throws {
    guard case .redAlert(let alert?)? = HarnessMessage(line: on) else { return }
    var banner = RedAlertBanner(alert: alert)
    let first = banner.press(.letAllGo)
    #expect(first)
    #expect(banner.showsSpinner(for: .letAllGo) && !banner.showsSpinner(for: .off))
    let second = banner.press(.off)
    #expect(!second && !banner.buttonsEnabled)
    banner.answered()
    #expect(banner.buttonsEnabled)
    let third = banner.press(.off)
    #expect(third)
  }

  @Test func onlyLetAllGoAndEndStartAWait() {
    var banner = RedAlertBanner(alert: RedAlert(topic: "t", started: "x"))
    let declare = banner.press(.declare)
    let status = banner.press(.status)
    #expect(!declare && !status && banner.waiting == nil)
  }

  @Test func oneHeldAgentIsSingular() {
    #expect(RedAlert(topic: "t", started: "x", held: ["a/x"]).bannerDetail.hasSuffix("1 agent held"))
  }
}
