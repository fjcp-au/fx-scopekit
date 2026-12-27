import Foundation
import MacsRemoteAPI
import Testing

/// `RemoteGate.readPassHost`: absent, a host and empty stay three different things through
/// the JSON, and a gate from an older Mac decodes with none.
struct RemoteGateReadPassTests {
  private func roundTrip(_ gate: RemoteGate) throws -> RemoteGate {
    try JSONDecoder().decode(RemoteGate.self, from: try JSONEncoder().encode(gate))
  }

  @Test func theHostSurvivesTheJSON() throws {
    #expect(try roundTrip(.approve(command: "c", detail: "d")).readPassHost == nil)
    #expect(
      try roundTrip(.approve(command: "c", detail: "d", readPassHost: "docs.rs")).readPassHost
        == "docs.rs")
    #expect(
      try roundTrip(.approve(command: "c", detail: "d", readPassHost: "")).readPassHost == "",
      "empty is offered with no host, not absent")
  }

  @Test func nilIsLeftOutOfTheJSON() throws {
    let json = String(
      decoding: try JSONEncoder().encode(RemoteGate.approve(command: "c", detail: "d")),
      as: UTF8.self)
    #expect(!json.contains("readPassHost"))
  }

  @Test func aGateFromBeforeItDecodesWithNone() throws {
    let json = #"{"kind":"approve","command":"c","detail":"d"}"#
    let gate = try JSONDecoder().decode(RemoteGate.self, from: Data(json.utf8))
    #expect(gate.isApproval)
    #expect(gate.readPassHost == nil)
  }
}
