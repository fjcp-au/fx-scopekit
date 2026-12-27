import Foundation
import Testing

@testable import MacroHarness

/// The `processes` event (maha's `docs/protocol.md`, "Declared processes").
struct DeclaredProcessesTests {
  /// maha's example line, as written there.
  private let mahaLine =
    #"{"type":"processes","items":[{"name":"install-page","title":"FXIsoscope install page","microspace":"apps/isos","state":"running","pid":4711,"log":"/Users/me/.local/state/fx-agents/macroharness/processes/fx-agents-0123456789abcdef/apps-isos-install-page.log"},{"name":"tunnel","microspace":"notes","state":"elsewhere","log":"/Users/me/.local/state/fx-agents/macroharness/processes/fx-agents-0123456789abcdef/notes-tunnel.log"}]}"#

  @Test func mahasExampleDecodes() {
    guard case .processes(let items)? = HarnessMessage(line: mahaLine) else {
      Issue.record("not decoded")
      return
    }
    let dir = "/Users/me/.local/state/fx-agents/macroharness/processes/fx-agents-0123456789abcdef/"
    #expect(
      items == [
        HarnessDeclaredProcess(
          name: "install-page", title: "FXIsoscope install page", microspace: "apps/isos",
          state: .running, pid: 4711,
          log: dir + "apps-isos-install-page.log"),
        HarnessDeclaredProcess(
          name: "tunnel", microspace: "notes", state: .elsewhere, pid: nil,
          log: dir + "notes-tunnel.log"),
      ])
    #expect(HarnessMessage(line: mahaLine)?.session == nil)
  }

  @Test func aTitleIsOptionalAndItsTextIsUntrusted() {
    let line = """
      {"type":"processes","items":[\
      {"name":"a","title":"Install\\u0007 page","microspace":"m","state":"running","log":"/l"},\
      {"name":"b","title":"","microspace":"m","state":"running","log":"/l"},\
      {"name":"c","title":7,"microspace":"m","state":"running","log":"/l"},\
      {"name":"d","microspace":"m","state":"running","log":"/l"}]}
      """
    guard case .processes(let items)? = HarnessMessage(line: line) else {
      Issue.record("not decoded")
      return
    }
    #expect(items.map(\.title) == ["Install page", nil, nil, nil], "absent, empty or odd reads as none")
  }

  @Test func everyStateAndAnUnknownOne() {
    let line = """
      {"type":"processes","items":[\
      {"name":"a","microspace":"m","state":"restarting","pid":1,"log":"/l"},\
      {"name":"b","microspace":"m","state":"failed","log":"/l"},\
      {"name":"c","microspace":"m","state":"paused","log":"/l"}]}
      """
    guard case .processes(let items)? = HarnessMessage(line: line) else {
      Issue.record("not decoded")
      return
    }
    #expect(items.map(\.state) == [.restarting, .failed, .unknown("paused")])
  }

  @Test func aHalfFormedItemIsSkippedAndTheRestKept() {
    let line = """
      {"type":"processes","items":[{"name":"a"},7,\
      {"name":"b","microspace":"m","state":"running","pid":2,"log":"/l"}]}
      """
    guard case .processes(let items)? = HarnessMessage(line: line) else {
      Issue.record("not decoded")
      return
    }
    #expect(items.map(\.name) == ["b"])
  }

  @Test func noItemsIsAnEmptyList() {
    guard case .processes(let items)? = HarnessMessage(line: #"{"type":"processes","items":[]}"#)
    else {
      Issue.record("not decoded")
      return
    }
    #expect(items.isEmpty)
  }

  @Test func theFeatureIsNamed() {
    #expect(HarnessFeature.processes == "processes")
  }
}
