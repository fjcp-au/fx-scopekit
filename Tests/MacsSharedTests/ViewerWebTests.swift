import Foundation
import Testing

@testable import MacsShared

/// The private scheme a viewer's web view loads through: the document's URL, and what
/// each URL the page asks for is, relative to the document's folder.
struct ViewerWebTests {
  private func asked(_ link: String, from document: String) -> ViewerWeb.Target? {
    let base = ViewerWeb.url(ofDocument: document)
    return URL(string: link, relativeTo: base).flatMap {
      ViewerWeb.target(of: $0.absoluteURL, document: document)
    }
  }

  @Test func theDocumentsUrlIsThePrivateSchemes() {
    let url = ViewerWeb.url(ofDocument: "docs/my page.html")
    #expect(url.scheme == "fx-viewer")
    #expect(url.host == "doc")
    #expect(url.lastPathComponent == "my page.html")
    #expect(ViewerWeb.target(of: url, document: "docs/my page.html") == .document)
  }

  @Test func aRelativeLinkIsAPathFromTheDocumentsFolder() {
    #expect(asked("style.css", from: "docs/page.html") == .resource("style.css"))
    #expect(asked("img/a%20b.png", from: "docs/page.html") == .resource("img/a b.png"))
    #expect(asked("./img/../img/a.png", from: "docs/page.html") == .resource("img/a.png"))
    #expect(asked("../shared/logo.svg", from: "docs/page.html") == .resource("../shared/logo.svg"))
  }

  @Test func aLinkThatClimbsOutOfTheRootIsStillSeenAsOne() {
    // The viewer session, not the web view, says what may be read.
    #expect(asked("../other/x.png", from: "page.html") == .resource("../other/x.png"))
    #expect(asked("../../x.png", from: "a/page.html") == .resource("../../x.png"))
  }

  @Test func anAnchorOrAQueryIsStillTheDocument() {
    #expect(asked("#part", from: "docs/page.html") == .document)
    #expect(asked("page.html?x=1", from: "docs/page.html") == .document)
  }

  @Test func otherSchemesAreNotThePrivateOne() {
    #expect(
      ViewerWeb.target(of: URL(string: "https://example.com/a.png")!, document: "a.html") == nil)
    #expect(ViewerWeb.target(of: URL(string: "file:///etc/passwd")!, document: "a.html") == nil)
    #expect(
      ViewerWeb.target(of: URL(string: "fx-viewer://elsewhere/a.png")!, document: "a.html") == nil)
  }

  @Test func aClickedLinkGoesToTheBrowserAnotherViewerOrNowhere() {
    let document = "docs/page.html"
    let base = ViewerWeb.url(ofDocument: document)
    func link(_ text: String) -> ViewerWeb.Link {
      ViewerWeb.link(to: URL(string: text, relativeTo: base)!.absoluteURL, document: document)
    }
    #expect(link("https://example.com/") == .web(URL(string: "https://example.com/")!))
    #expect(link("#part") == .anchor)
    #expect(link("other.html") == .file("other.html"))
    #expect(link("../README.md#intro") == .file("../README.md"))
    #expect(link("file:///etc/passwd") == .none)
    #expect(link("javascript:alert(1)") == .none)
  }

  @Test func theRulesBlockEverythingButThePrivateSchemeAndData() throws {
    let rules = try #require(
      try JSONSerialization.jsonObject(with: Data(ViewerWeb.blockRules.utf8)) as? [[String: Any]])
    func rule(_ index: Int) -> (filter: String?, action: String?) {
      (
        (rules[index]["trigger"] as? [String: Any])?["url-filter"] as? String,
        (rules[index]["action"] as? [String: Any])?["type"] as? String
      )
    }
    #expect(rule(0).filter == ".*")
    #expect(rule(0).action == "block", "everything first, http, https and file among it")
    let letThrough = rules.dropFirst().compactMap {
      ($0["trigger"] as? [String: Any])?["url-filter"] as? String
    }
    #expect(letThrough == ["^fx-viewer:", "^data:"])
    #expect(
      rules.dropFirst().allSatisfy {
        ($0["action"] as? [String: Any])?["type"] as? String == "ignore-previous-rules"
      })
  }
}
