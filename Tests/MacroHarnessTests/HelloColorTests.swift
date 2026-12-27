import MacsSharedCore
import Testing

@testable import MacroHarness

/// A `hello`'s `color` (maha 1, backlog item 20261124013616).
@Suite struct HelloColorTests {
  private func hello(_ extra: String) -> String {
    #"{"type":"hello","protocol":1,"version":"1","kinds":[],"root":"/r","client":1"# + extra + "}"
  }

  @Test func theColorIsReadAsSentAndParsedToTheWindowColor() {
    let info = HarnessHelloInfo(line: hello(#","color":"navy""#))
    #expect(info?.color == "navy")
    #expect(info?.windowColor == .named(.navy))
    #expect(
      HarnessHelloInfo(line: hello(#","color":" #00FF0080 ""#))?.windowColor
        == .rgb(RGBA(red: 0, green: 1, blue: 0, alpha: 128.0 / 255)))
  }

  @Test func absentEmptyNoneOrBadIsNoColor() {
    #expect(HarnessHelloInfo(line: hello(""))?.color == nil)
    #expect(HarnessHelloInfo(line: hello(#","color":"  ""#))?.color == nil)
    #expect(HarnessHelloInfo(line: hello(#","color":3"#))?.color == nil)
    #expect(HarnessHelloInfo(line: hello(#","color":"none""#))?.color == "none")
    #expect(HarnessHelloInfo(line: hello(#","color":"none""#))?.windowColor == nil)
    #expect(HarnessHelloInfo(line: hello(#","color":"plum""#))?.windowColor == nil)
    #expect(HarnessHelloInfo(line: hello(""))?.windowColor == nil)
  }

  @Test func theOldShapeStillEqualsAndTheColorCounts() {
    #expect(HarnessHelloInfo(line: hello("")) == HarnessHelloInfo())
    #expect(HarnessHelloInfo(color: "navy") != HarnessHelloInfo())
  }
}
