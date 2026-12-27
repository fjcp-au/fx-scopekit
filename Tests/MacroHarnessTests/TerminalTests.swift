import Foundation
import MacroHarness
import Testing

/// Terminal sessions' own traffic (fx-macroharness 0.5.0): bytes as base64 both ways,
/// the size and its controller, and the start payload.
struct TerminalTests {
  private func object(_ text: String?) throws -> NSDictionary {
    let text = try #require(text)
    return try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? NSDictionary)
  }

  @Test func theStartPayloadCarriesOnlyWhatsGiven() throws {
    #expect(harnessTerminalStartPayload() == nil)
    #expect(harnessTerminalStartPayload(cwd: ".") == nil, "the location itself is the default")
    #expect(
      try object(harnessTerminalStartPayload(cwd: "docs/api", rows: 40, cols: 120))
        == ["cwd": "docs/api", "rows": 40, "cols": 120] as NSDictionary)
    #expect(try object(harnessTerminalStartPayload(rows: 30, cols: 90)) == ["rows": 30, "cols": 90] as NSDictionary)
    #expect(
      try object(harnessTerminalStartPayload(env: ["ZDOTDIR": "/shim", "USER_ZDOTDIR": "/mine"]))
        == ["env": ["ZDOTDIR": "/shim", "USER_ZDOTDIR": "/mine"]] as NSDictionary)
    #expect(harnessTerminalStartPayload(env: [:]) == nil, "an empty env is left out")
  }

  @Test func eventsDecode() {
    #expect(
      HarnessTerminalEvent(payload: #"{"type":"output","data":"JCBscw0K"}"#)
        == .output(Data("$ ls\r\n".utf8)))
    #expect(
      HarnessTerminalEvent(payload: #"{"type":"size","rows":40,"cols":120,"control":true}"#)
        == .size(rows: 40, cols: 120, control: true))
    #expect(
      HarnessTerminalEvent(payload: #"{"type":"size","rows":40,"cols":120}"#)
        == .size(rows: 40, cols: 120, control: false), "no control field: not in control")
    #expect(HarnessTerminalEvent(payload: #"{"type":"bell"}"#) == .unknown(type: "bell"))
    #expect(HarnessTerminalEvent(payload: #"{"type":"output","data":"%%%"}"#) == .unknown(type: "output"))
    #expect(HarnessTerminalEvent(payload: #"{"type":"size","rows":true,"cols":1}"#) == .unknown(type: "size"))
    #expect(HarnessTerminalEvent(payload: "not json") == nil)
  }

  @Test func inputsEncode() throws {
    #expect(
      try object(HarnessTerminalInput.input(Data("ls\r".utf8)).payload)
        == ["type": "input", "data": "bHMN"] as NSDictionary)
    #expect(
      try object(HarnessTerminalInput.resize(rows: 40, cols: 120).payload)
        == ["type": "resize", "rows": 40, "cols": 120] as NSDictionary)
    #expect(
      try object(HarnessTerminalInput.takeControl(rows: 30, cols: 100).payload)
        == ["type": "take-control", "rows": 30, "cols": 100] as NSDictionary)
    #expect(
      try object(HarnessTerminalInput.takeControl(rows: 30, cols: nil).payload)
        == ["type": "take-control"] as NSDictionary, "both or neither")
  }

  @Test func bytesThatArentUTF8SurviveTheRoundTrip() throws {
    let bytes = Data([0xE2, 0x82, 0x1B, 0x5B, 0xFF, 0x00])
    let payload = try object(HarnessTerminalInput.input(bytes).payload)
    let data = try #require(payload["data"] as? String)
    #expect(HarnessTerminalEvent(payload: #"{"type":"output","data":"\#(data)"}"#) == .output(bytes))
  }
}
