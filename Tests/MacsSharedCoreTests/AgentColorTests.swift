import Testing

@testable import MacsSharedCore

/// An agent's background colour (backlog items 073538 and 053818).
struct AgentColorTests {
  @Test func theSameIDGivesTheSameNameEveryRun() {
    // FNV-1a 64 of "a" is 0xaf63dc4c8601ec8c: a fixed value, never Swift's Hasher.
    #expect(AgentColor.hash("a") == 0xaf63_dc4c_8601_ec8c)
    #expect(AgentColor.hash("") == 0xcbf2_9ce4_8422_2325)
    let id = "2026-12-06-001711+0800"
    #expect(AgentColor.name(forID: id) == AgentColor.name(forID: id))
    #expect(AgentColor.name(forID: id) == WindowColor.Name.core[Int(AgentColor.hash(id) % 7)])
  }

  @Test func everyCoreNameIsReachableAndNoExtraIsHashed() {
    var seen = Set<WindowColor.Name>()
    for number in 0..<500 { seen.insert(AgentColor.name(forID: "2026-12-\(number)")) }
    #expect(seen == Set(WindowColor.Name.core))
    #expect(seen.isDisjoint(with: WindowColor.Name.extras))
  }

  @Test func aPinWins() {
    let id = "2026-12-06-001711+0800"
    #expect(AgentColor.name(forID: id, pins: [id: "magenta"]) == .magenta, "an extra by pin")
    #expect(AgentColor.name(forID: id, pins: [id: " Navy "]) == .navy, "case and spaces ignored")
    #expect(AgentColor.name(forID: id, pins: ["other": "navy"]) == AgentColor.name(forID: id))
  }

  @Test func aBadPinIsIgnoredAndListed() {
    let id = "2026-12-06-001711+0800"
    let hashed = AgentColor.name(forID: id)
    #expect(AgentColor.name(forID: id, pins: [id: "plum"]) == hashed)
    #expect(AgentColor.name(forID: id, pins: [id: "teal"]) == hashed, "a system name is not the palette")
    #expect(AgentColor.badPins([id: "plum", "b": "navy", "a": "red"]) == [id, "a"], "sorted")
  }

  @Test func aNonePinGivesNoColour() {
    let id = "2026-12-06-001711+0800"
    #expect(AgentColor.name(forID: id, pins: [id: "none"], default: .auto) == nil)
    #expect(AgentColor.name(forID: id, pins: [id: " None "], default: .auto) == nil, "case and spaces")
    #expect(AgentColor.pin(id, [id: "none"]) == .some(nil))
    #expect(AgentColor.pinned(id, [id: "none"]) == nil)
    #expect(AgentColor.badPins([id: "none"]).isEmpty)
  }

  @Test func theDefaultNoneGivesNoColourUnlessPinned() {
    let id = "2026-12-06-001711+0800"
    #expect(AgentColor.name(forID: id, pins: [:], default: .none) == nil)
    #expect(AgentColor.name(forID: id, pins: ["other": "navy"], default: .none) == nil)
    #expect(AgentColor.name(forID: id, pins: [id: "navy"], default: .none) == .navy, "a pin beats it")
    #expect(AgentColor.name(forID: id, pins: [id: "plum"], default: .none) == nil, "a bad pin is not the hash")
  }

  @Test func theDefaultAutoIsTheHash() {
    let id = "2026-12-06-001711+0800"
    #expect(AgentColor.name(forID: id, pins: [:], default: .auto) == AgentColor.name(forID: id))
    #expect(AgentColor.name(forID: id, pins: [id: "plum"], default: .auto) == AgentColor.name(forID: id))
    #expect(AgentColor.name(forID: id, pins: [id: "magenta"], default: .auto) == .magenta)
  }

  @Test func textKeepsItsContrastOnEveryTintInBothModes() throws {
    let black = RGBA(red: 0, green: 0, blue: 0)
    let white = RGBA(red: 1, green: 1, blue: 1)
    for name in WindowColor.Name.allCases where name.isPalette {
      let light = try #require(AgentColor.tint(name, over: AgentColor.plainLight, dark: false))
      let dark = try #require(AgentColor.tint(name, over: AgentColor.plainDark, dark: true))
      #expect(AgentColor.contrast(black, light) >= 12, "\(name) light")
      #expect(AgentColor.contrast(white, dark) >= 7, "\(name) dark")
    }
    #expect(AgentColor.tint(.teal, over: AgentColor.plainLight, dark: false) == nil)
  }

  @Test func theTintIsLightAndKeepsTheHue() throws {
    let tint = try #require(AgentColor.tint(.vermilion, over: AgentColor.plainLight, dark: false))
    #expect(tint.red > tint.blue, "still vermilion")
    #expect(abs(tint.red - (1 - 0.16 * (1 - RGBA(hex: 0xD55E00).red))) < 1e-9)
    #expect(tint.green > 0.8, "light, not the swatch")
  }
}
