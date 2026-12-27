import Foundation
import Testing

@testable import MacroHarness

/// `process-stop`, `process-start` and the `stopped` state (fx-macroharness `docs/protocol.md`,
/// "Declared processes"; backlog item 064538).
struct ProcessControlTests {
  private static let helloWith =
    #"{"type":"hello","protocol":1,"version":"1.140.0","kinds":["agent"],"root":"/r","client":1,"features":["processes","process-control"]}"#
  private static let helloWithout =
    #"{"type":"hello","protocol":1,"version":"1.139.0","kinds":["agent"],"root":"/r","client":1,"features":["processes"]}"#

  private func client(hello: String?, written: ReminderCancelTests.Written = .init())
    -> HarnessClient
  {
    let transport = DecideTests.Answering { _ in
      written.increment()
      return .failed("no reply")
    }
    let client = HarnessClient(transport: transport, deliver: { _ in })
    if let hello { client.receive(line: hello) }
    return client
  }

  private func object(_ line: String) throws -> [String: String] {
    try #require(
      try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: String])
  }

  @Test func theRequestsAreWrittenAsTheDocsShowThem() throws {
    let stop = HarnessRequest.processStop(microspace: "apps/isos", name: "install-page")
    #expect(
      try object(stop.wireLine(req: "r1"))
        == [
          "type": "process-stop", "req": "r1", "microspace": "apps/isos", "name": "install-page",
        ])
    let start = HarnessRequest.processStart(microspace: "apps/isos", name: "install-page")
    #expect(
      try object(start.wireLine(req: "r2"))
        == [
          "type": "process-start", "req": "r2", "microspace": "apps/isos",
          "name": "install-page",
        ])
    #expect(stop.session == nil)
    #expect(start.session == nil)
  }

  @Test func aStoppedStateDecodes() {
    #expect(HarnessProcessState(wire: "stopped") == .stopped)
    #expect(HarnessProcessState(wire: "paused") == .unknown("paused"))
  }

  @Test func theFeatureOffersControl() {
    #expect(HarnessFeature.processControl == "process-control")
    #expect(client(hello: Self.helloWith).canControlProcesses)
    #expect(!client(hello: Self.helloWithout).canControlProcesses, "an older maha")
    #expect(!client(hello: nil).canControlProcesses, "before the hello")
  }

  @Test func stoppingAndStartingSendOneRequestEach() async throws {
    let written = ReminderCancelTests.Written()
    let client = client(hello: Self.helloWith, written: written)
    client.stopProcess(microspace: "m", name: "n")
    client.startProcess(microspace: "m", name: "n")
    for _ in 0..<100 where written.count < 2 { try await Task.sleep(for: .milliseconds(20)) }
    #expect(written.count == 2)
  }
}
