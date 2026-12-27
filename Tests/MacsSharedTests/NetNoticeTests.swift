import Testing

@testable import MacsShared

@Suite struct NetNoticeTests {
  @Test func netReportsAreRecognisedWithoutTheirBrackets() {
    #expect(NetNotice("[net: allowed example.com:443]")?.line == "net: allowed example.com:443")
    #expect(NetNotice("[net: allowed h:443 × 3]")?.line == "net: allowed h:443 × 3")
    #expect(NetNotice("net: DENIED h:1 --- why")?.line == "net: DENIED h:1 --- why")
    #expect(NetNotice("[conversation switched]") == nil)
    #expect(NetNotice("[network: something else]") == nil)
  }

  @Test func aDenialIsAProblemByItsSeverityOrItsWord() {
    let denied = NetNotice("[net: DENIED h:1 --- add { action = \"allow\" }]")!
    let allowed = NetNotice("[net: allowed h:1]")!
    #expect(denied.isProblem(severity: "warning"))
    #expect(denied.isProblem(severity: nil))
    #expect(!allowed.isProblem(severity: "info"))
    #expect(!allowed.isProblem(severity: nil))
    #expect(NetNotice("[net: proxy: could not start]")!.isProblem(severity: nil))
    // A stated severity wins over the word.
    #expect(!denied.isProblem(severity: "info"))
  }
}
