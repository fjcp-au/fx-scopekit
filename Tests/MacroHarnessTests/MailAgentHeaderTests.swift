import Foundation
@testable import MacroHarness
import MamaProtocol
import Testing

/// The `from-agent` and `to-agent` headers: they fill in where the stamp lookup found nothing.
@Suite struct MailAgentHeaderTests {
  private let unresolved = MailAddressDisplay(code: "arch", name: .unresolved("2026-11-20-101500+1100"))
  private let receiver = MailAddressDisplay(code: "arch", name: .receiver)

  @Test func aHeaderFillsInWhereTheLookupFoundNothing() {
    #expect(MailAddressDisplay.text(agentHeader: "arch/comms", fallback: receiver) == "arch/comms")
    #expect(MailAddressDisplay.text(agentHeader: "arch/comms", fallback: unresolved) == "arch/comms")
  }

  @Test func aResolvedLookupWinsOverAStaleHeader() {
    let resolved = MailAddressDisplay(code: "arch", name: .conversation("coordinator"))
    #expect(MailAddressDisplay.text(agentHeader: "arch/comms", fallback: resolved) == "arch/coordinator")
  }

  @Test func aMissingOrBlankHeaderFallsBackToTheLookup() {
    #expect(MailAddressDisplay.text(agentHeader: nil, fallback: unresolved) == "arch/2026-11-20-101500+1100")
    #expect(MailAddressDisplay.text(agentHeader: "  ", fallback: receiver) == "arch/(recipient)")
  }

  @Test func aHeaderWithAnotherCodeIsIgnored() {
    #expect(MailAddressDisplay.text(agentHeader: "miha/engineer", fallback: receiver) == "arch/(recipient)")
    #expect(MailAddressDisplay.text(agentHeader: "arch", fallback: receiver) == "arch/(recipient)")
    #expect(MailAddressDisplay.text(agentHeader: "arch/", fallback: receiver) == "arch/(recipient)")
  }

  @Test func controlCharactersInAHeaderAreDropped() {
    #expect(MailAddressDisplay.text(agentHeader: "arch/co\u{7}mms", fallback: receiver) == "arch/comms")
  }

  @Test func theMoverFramesCarryTheHeadersWhenTheyHaveThemAndToleratesNone() throws {
    let with = MacromailEvent(
      line: """
        {"type":"delivered","id":"a.md","from":"miha","to":"arch","from_path":"/f","to_path":"/t",\
        "at":"2026-11-29T13:00:00+08:00","from_agent":"miha/engineer","to_agent":"arch/comms"}
        """)
    guard case .delivered(let d)? = with else { Issue.record("not delivered"); return }
    #expect(d.fromAgent == "miha/engineer" && d.toAgent == "arch/comms")
    let without = MacromailEvent(
      line: """
        {"type":"delivered","id":"a.md","from":"miha","to":"arch","from_path":"/f","to_path":"/t",\
        "at":"2026-11-29T13:00:00+08:00"}
        """)
    guard case .delivered(let o)? = without else { Issue.record("not delivered"); return }
    #expect(o.fromAgent == nil && o.toAgent == nil)
  }

  @Test func anInboxMessageCarriesTheHeadersWhenItHasThem() throws {
    let line = """
      {"type":"microboxes","microboxes":[{"path":"/p","address":"arch","state":"ok","waiting":0,\
      "held":0,"inbox":2,"inbox_messages":[{"id":"a.md","from_agent":"miha/engineer",\
      "to_agent":"arch/comms"},{"id":"b.md"}]}]}
      """
    guard case .microboxes(let boxes)? = MacromailEvent(line: line) else {
      Issue.record("not microboxes"); return
    }
    let messages = boxes[0].inboxMessages
    #expect(messages[0].fromAgent == "miha/engineer" && messages[0].toAgent == "arch/comms")
    #expect(messages[1].fromAgent == nil && messages[1].toAgent == nil)
  }
}
