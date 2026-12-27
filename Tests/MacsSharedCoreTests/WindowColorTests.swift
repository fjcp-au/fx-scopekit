import Testing

@testable import MacsSharedCore

/// The window colour's values and the band's tint arithmetic (backlog item
/// 20261124012902).
struct WindowColorTests {
  // MARK: Parsing

  @Test func everyPaletteNameParses() {
    for name in WindowColor.Name.allCases {
      #expect(WindowColor.parse(name.rawValue) == .some(.named(name)))
    }
    #expect(WindowColor.parse(" Indigo ") == .some(.named(.indigo)), "case and spaces ignored")
    #expect(WindowColor.parse("Vermilion") == .some(.named(.vermilion)))
  }

  @Test func theOldSystemNamesStillParse() {
    for word in [
      "red", "orange", "yellow", "green", "mint", "teal", "cyan", "blue", "indigo", "purple",
      "pink", "brown",
    ] {
      #expect(WindowColor.parse(word) == .some(.named(WindowColor.Name(rawValue: word)!)), "\(word)")
    }
    #expect(!WindowColor.Name.teal.isPalette, "not colour-blind-safe")
    #expect(WindowColor.Name.yellow.isPalette, "yellow is the palette's now")
  }

  // MARK: The palette (item 20261124133722)

  @Test func thePaletteIsTheCoreSetThenTheExtrasAndComesFirst() {
    #expect(WindowColor.Name.core == [.navy, .steel, .violet, .vermilion, .yellow, .stone, .ink])
    #expect(WindowColor.Name.extras == [.magenta, .cream])
    let palette = WindowColor.Name.core + WindowColor.Name.extras
    #expect(Array(WindowColor.Name.allCases.prefix(palette.count)) == palette)
    #expect(WindowColor.Name.allCases.filter(\.isPalette) == palette)
  }

  @Test func thePalettesValuesAreTheDesigns() {
    #expect(WindowColor.Name.navy.swatch == RGBA(hex: 0x332288))
    #expect(WindowColor.Name.navy.band(dark: false) == RGBA(hex: 0x867DB5))
    #expect(WindowColor.Name.navy.band(dark: true) == RGBA(hex: 0x332866))
    #expect(WindowColor.Name.stone.band(dark: false) == RGBA(hex: 0xB4B4B4))
    #expect(WindowColor.Name.ink.band(dark: true) == RGBA(hex: 0x0E141E))
    #expect(WindowColor.Name.cream.swatch == RGBA(hex: 0xEEEEBB))
    #expect(WindowColor.Name.cream.band(dark: true) == RGBA(hex: 0x8C8A6A))
    #expect(RGBA(hex: 0xFF8000) == RGBA(red: 1, green: 128.0 / 255, blue: 0))
    for name in WindowColor.Name.allCases where name.isPalette {
      #expect(name.band(dark: false) != name.band(dark: true), "\(name): set per mode")
    }
    #expect(WindowColor.Name.blue.swatch == nil)
    #expect(WindowColor.Name.blue.band(dark: false) == nil)
  }

  @Test func aPaletteBandIsItsOwnWhenActiveAndSixtyPercentOfTheWayWhenNot() throws {
    let white = RGBA(red: 1, green: 1, blue: 1)
    let active = WindowColor.paletteBand(.steel, over: white, dark: false, active: true)
    #expect(active == RGBA(hex: 0xACC8E4))
    let inactive = try #require(
      WindowColor.paletteBand(.steel, over: white, dark: false, active: false))
    let band = RGBA(hex: 0xACC8E4)
    #expect(abs(inactive.red - (1 + (band.red - 1) * 0.6)) < 1e-9)
    #expect(abs(inactive.blue - (1 + (band.blue - 1) * 0.6)) < 1e-9)
    #expect(WindowColor.paletteBand(.teal, over: white, dark: false, active: true) == nil)
  }

  @Test func noneIsNoColour() {
    #expect(WindowColor.parse("none") == .some(nil))
    #expect(WindowColor.parse("NONE") == .some(nil))
  }

  @Test func rgbIsOpaque() {
    #expect(
      WindowColor.parse("#ff0080") == .some(.rgb(RGBA(red: 1, green: 0, blue: 128.0 / 255))))
  }

  @Test func rgbaKeepsItsAlpha() {
    #expect(
      WindowColor.parse("#00FF0080")
        == .some(.rgb(RGBA(red: 0, green: 1, blue: 0, alpha: 128.0 / 255))))
  }

  @Test(arguments: [
    "", "plum", "grey", "#", "#fff", "#12345", "#1234567", "#123456789", "#GG0000", "ff0000",
    "#ff 000", "-#ff0000",
  ])
  func badValuesParseToNothing(text: String) {
    #expect(WindowColor.parse(text) == nil)
  }

  @Test func theProblemNamesTheKeyAndTheForms() throws {
    let problem = WindowColor.problem(key: "color", value: "plum")
    #expect(problem.contains("`color = \"plum\"`"))
    #expect(problem.contains("teal"))
    #expect(problem.contains("#RRGGBBAA"))
    let navy = try #require(problem.range(of: "navy"))
    let red = try #require(problem.range(of: "red,"))
    #expect(navy.lowerBound < red.lowerBound, "the palette first")
  }

  // MARK: The band's tint

  @Test func theStrengthIsFiftyFivePercentInLightAndSixtyInDark() {
    #expect(WindowColor.bandStrength(dark: false, active: true) == 0.55)
    #expect(WindowColor.bandStrength(dark: true, active: true) == 0.60)
  }

  @Test func anInactiveWindowKeepsSixtyPercentOfItsTint() {
    #expect(abs(WindowColor.bandStrength(dark: false, active: false) - 0.33) < 1e-9)
    #expect(abs(WindowColor.bandStrength(dark: true, active: false) - 0.36) < 1e-9)
    #expect(WindowColor.bandStrength(dark: true, active: false) > 0, "never vanishes")
  }

  @Test func theMixLaysTheColourOverTheBase() {
    let white = RGBA(red: 1, green: 1, blue: 1)
    let red = RGBA(red: 1, green: 0, blue: 0)
    let mixed = WindowColor.mix(red, over: white, strength: 0.3)
    #expect(mixed.red == 1)
    #expect(abs(mixed.green - 0.7) < 1e-9)
    #expect(abs(mixed.blue - 0.7) < 1e-9)
    #expect(mixed.alpha == 1, "opaque over an opaque base")
  }

  @Test func theColoursAlphaScalesTheStrength() {
    let black = RGBA(red: 0, green: 0, blue: 0)
    let halfWhite = RGBA(red: 1, green: 1, blue: 1, alpha: 0.5)
    let mixed = WindowColor.mix(halfWhite, over: black, strength: 0.4)
    #expect(abs(mixed.red - 0.2) < 1e-9)
    #expect(mixed.alpha == 1)
  }

  @Test func noStrengthIsTheBaseAndTheMixStaysInRange() {
    let base = RGBA(red: 0.2, green: 0.4, blue: 0.6)
    let color = RGBA(red: 1, green: 0, blue: 1)
    #expect(WindowColor.mix(color, over: base, strength: 0) == base)
    let full = WindowColor.mix(color, over: base, strength: 5)
    #expect(abs(full.red - color.red) < 1e-9, "clamped at full")
    #expect(abs(full.green - color.green) < 1e-9, "clamped at full")
    #expect(abs(full.blue - color.blue) < 1e-9, "clamped at full")
    #expect(full.alpha == base.alpha)
  }
}
