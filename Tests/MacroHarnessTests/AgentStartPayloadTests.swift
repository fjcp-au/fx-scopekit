import Foundation
import Testing

@testable import MacroHarness

@Suite struct AgentStartPayloadTests {
  @Test func aFileAndItsViewGoTogether() throws {
    let text = try #require(harnessAgentStartPayload(file: "docs/notes.md", view: .editor))
    let object = try #require(HarnessJSON.object(text))
    #expect(object["file"] as? String == "docs/notes.md")
    #expect(object["view"] as? String == "editor")
    let viewer = try #require(harnessAgentStartPayload(file: "a.svg", view: .viewer))
    #expect(HarnessJSON.object(viewer)?["view"] as? String == "viewer")
  }

  @Test func halfAPairOrNeitherSendsNothing() {
    #expect(harnessAgentStartPayload() == nil)
    #expect(harnessAgentStartPayload(file: "docs/notes.md") == nil)
    #expect(harnessAgentStartPayload(view: .editor) == nil)
    #expect(harnessAgentStartPayload(file: "", view: .editor) == nil)
  }

  @Test func theStartRequestCarriesItAsItsPayload() throws {
    let payload = harnessAgentStartPayload(file: "docs/notes.md", view: .viewer)
    let line = HarnessRequest.start(kind: HarnessKind.agent, location: "ms", payload: payload)
    let wire = try #require(HarnessJSON.object(line.wireLine(req: "r1")))
    let sent = try #require(wire["payload"] as? [String: Any])
    #expect(wire["kind"] as? String == "agent")
    #expect(sent["file"] as? String == "docs/notes.md")
    #expect(sent["view"] as? String == "viewer")
  }
}
