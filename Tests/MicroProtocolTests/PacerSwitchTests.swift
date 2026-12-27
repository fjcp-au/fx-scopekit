import Foundation
import MacsSharedCore
import Testing

@testable import MicroProtocol

/// `account_switch` on the `pacing` event (mitp 7.17.0, `docs/pacing.md`) and its words in the
/// Pacer pane (arch's `docs/2026-12-02-pacer-switches-accounts-design.md`).
struct PacerSwitchTests {
  private func pacing(_ switchJSON: String?) -> Pacing {
    let extra = switchJSON.map { #","account_switch":"# + $0 } ?? ""
    let json =
      #"{"policy":"finish","speed":"on-course","slots":2,"in_use":1,"reason":"window","#
      + #""limiting_window":"five_hour","observed_at":1796072400"# + extra + "}"
    let object = try? JSONSerialization.jsonObject(with: Data(json.utf8))
    return Pacing(object: object as? [String: Any] ?? [:])
  }

  private func note(_ switchJSON: String?) -> String? {
    PacerPane(pacing(switchJSON), now: Date(timeIntervalSince1970: 1_796_072_400)).switchNote
  }

  @Test func theSwitchDecodes() {
    #expect(
      pacing(#"{"from":"default","to":"work","why":"spent"}"#).accountSwitch
        == PaceAccountSwitch(from: "default", to: "work", why: .spent))
    #expect(pacing(nil).accountSwitch == nil, "none before a switch, or from an older harness")
  }

  @Test func everyWhyIsKnown() {
    let words: [(String, PaceAccountSwitch.Why)] = [
      ("spent", .spent), ("lifted", .lifted), ("failed", .failed), ("all-spent", .allSpent),
      ("pinned", .pinned), ("tomorrow", .unknown),
    ]
    for (wire, why) in words {
      #expect(pacing(#"{"from":"a","to":"b","why":"\#(wire)"}"#).accountSwitch?.why == why)
    }
    #expect(pacing(#"{"from":"a","to":"b"}"#).accountSwitch?.why == .unknown, "no why")
  }

  @Test func anAllSpentSwitchHasNoTarget() {
    #expect(
      pacing(#"{"from":"work","to":"","why":"all-spent"}"#).accountSwitch
        == PaceAccountSwitch(from: "work", to: nil, why: .allSpent))
  }

  @Test func theNamesAreCleanedAndCut() {
    let hostile = #"w\u001b[0mo"# + String(repeating: "z", count: 40)
    let name = pacing(#"{"from":"a\u0007b","to":"\#(hostile)","why":"spent"}"#).accountSwitch
    #expect(name?.from == "ab")
    #expect(name?.to?.count == 32)
    #expect(name?.to?.hasPrefix("w[0moz") == true)
  }

  @Test func aSwitchOfTheWrongTypeIsAbsent() {
    #expect(pacing(#""spent""#).accountSwitch == nil)
    #expect(pacing(#"[1]"#).accountSwitch == nil)
  }

  @Test func eachWhyHasItsWords() {
    #expect(note(#"{"from":"default","to":"anthropic2","why":"spent"}"#) == "On anthropic2: anthropic1 spent")
    #expect(note(#"{"from":"anthropic2","to":"default","why":"lifted"}"#) == "Back on anthropic1: its limit lifted")
    #expect(
      note(#"{"from":"anthropic2","to":"default","why":"failed"}"#)
        == "Couldn't switch to anthropic1, still on anthropic2")
    #expect(note(#"{"from":"anthropic2","to":"","why":"all-spent"}"#) == "Every account is spent")
    #expect(note(#"{"from":"default","to":"anthropic2","why":"pinned"}"#) == "On anthropic2: your choice")
  }

  @Test func whatTheWireLeavesOutStillReads() {
    #expect(note(#"{"to":"work","why":"spent"}"#) == "On work: the previous account spent")
    #expect(note(#"{"from":"a","why":"spent"}"#) == "Switched account")
    #expect(note(#"{"from":"a","why":"failed"}"#) == "Couldn't switch account, still on a")
    #expect(note(#"{"from":"a","to":"b","why":"later"}"#) == "On b", "an unknown why, a bare switch")
    #expect(note(#"{}"#) == "Switched account")
  }

  @Test func noSwitchIsNoNote() {
    #expect(note(nil) == nil)
  }
}
