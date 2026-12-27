import Foundation
import Testing

@testable import EditorCore

/// The one rule for which file a transcript link opens (035721).
struct FileLinksTests {
  let withRoot = FileLinks.Base(microspace: "/fx/scki", macrospace: "/fx", home: "/Users/me/home")
  let noRoot = FileLinks.Base(microspace: "/work/proj", macrospace: nil, home: nil)

  private func path(_ link: String, _ base: FileLinks.Base) -> String? {
    FileLinks.resolve(link, base: base)?.path
  }

  // MARK: - Opens

  @Test func aRelativePathJoinsTheMicrospace() {
    #expect(path("docs/a.md", withRoot) == "/fx/scki/docs/a.md")
    #expect(path("a.md", withRoot) == "/fx/scki/a.md")
    #expect(path("./docs/../a.md", withRoot) == "/fx/scki/a.md")
  }

  @Test func aSiblingMicrospaceOpensUnderTheMacrospace() {
    let got = FileLinks.resolve("../arch/README.md", base: withRoot)
    #expect(got?.path == "/fx/arch/README.md")
    #expect(got?.inside == true)
  }

  @Test func theMacrospaceSpellingOpens() {
    #expect(path("$(macrospace)/arch/a.svg", withRoot) == "/fx/arch/a.svg")
    #expect(path("$/docs/a.md", withRoot) == "/fx/scki/docs/a.md")
  }

  @Test func anAbsolutePathUnderTheRootOpens() {
    #expect(path("/fx/arch/a.md", withRoot) == "/fx/arch/a.md")
    #expect(path("file:///fx/arch/a.md", withRoot) == "/fx/arch/a.md")
    #expect(path("file://localhost/fx/arch/a.md", withRoot) == "/fx/arch/a.md")
    #expect(path("/fx//arch/./a.md", withRoot) == "/fx/arch/a.md")
  }

  @Test func aPlaceComesBack() {
    #expect(FileLinks.resolve("../arch/a.md:42", base: withRoot)?.place == EditorPlace(line: 42))
    #expect(FileLinks.resolve("$(macrospace)/a.md:42:7", base: withRoot)?.place == EditorPlace(line: 42, column: 7))
    #expect(FileLinks.resolve("/fx/arch/a.md:42", base: withRoot)?.place == EditorPlace(line: 42))
    #expect(FileLinks.resolve("file:///fx/a.md#L42", base: withRoot)?.place == EditorPlace(line: 42))
    #expect(FileLinks.resolve("a.md#L3-L9", base: withRoot)?.place == EditorPlace(line: 3, endLine: 9))
  }

  @Test func percentEscapesAreDecodedOnce() {
    #expect(path("docs/a%20b.md", withRoot) == "/fx/scki/docs/a b.md")
    #expect(path("docs/a%2520b.md", withRoot) == "/fx/scki/docs/a%20b.md")
  }

  @Test func homeOpensOnlyWithAHome() {
    #expect(path("~/notes/a.md", withRoot) == "/Users/me/home/notes/a.md")
    #expect(path("~/notes/a.md", noRoot) == nil)
  }

  @Test func noMacrospaceKeepsAnInnerDotDotInTheMicrospace() {
    let got = FileLinks.resolve("a/../b.md", base: noRoot)
    #expect(got?.path == "/work/proj/b.md")
    #expect(got?.inside == true)
  }

  // MARK: - Outside the bound

  @Test func anAbsolutePathOutsideTheRootComesBackNotInside() {
    let got = FileLinks.resolve("/etc/hosts", base: withRoot)
    #expect(got?.path == "/etc/hosts")
    #expect(got?.inside == false)
    #expect(FileLinks.resolve("/fx", base: withRoot)?.inside == false)
    #expect(FileLinks.resolve("/fxx/a.svg", base: withRoot)?.inside == false)
  }

  @Test func aDotDotThatEndsOutsideIsRefused() {
    #expect(path("../../a.svg", withRoot) == nil)
    #expect(path("/fx/../a.svg", withRoot) == nil)
    #expect(path("../a.svg", noRoot) == nil)
    #expect(path("$(macrospace)/../a.svg", withRoot) == nil)
  }

  // MARK: - Refusals

  @Test func thingsThatAreNotFilesAreRefused() {
    #expect(path("", withRoot) == nil)
    #expect(path("word", withRoot) == nil)
    #expect(path("a://b", withRoot) == nil)
    #expect(path("a/b\nc.md", withRoot) == nil)
    #expect(path(" docs/a.md", withRoot) == nil)
    #expect(path("$VAR/x", withRoot) == nil)
    #expect(path("~other/x", withRoot) == nil)
  }

  @Test func theMacrospaceSpellingNeedsARoot() {
    #expect(path("$(macrospace)/a.svg", noRoot) == nil)
    let emptyRoot = FileLinks.Base(microspace: "/work/proj", macrospace: "")
    #expect(path("$(macrospace)/a.svg", emptyRoot) == nil)
  }

  @Test func aFileUrlOnAnotherHostIsRefused() {
    #expect(path("file://otherhost/fx/a.md", withRoot) == nil)
    #expect(path("file:docs/a.md", withRoot) == "/fx/scki/docs/a.md")
  }

  // MARK: - normalised

  @Test func normalisedWalksDotsAndRefusesAClimb() {
    #expect(FileLinks.normalised("a/./b/../c") == "a/c")
    #expect(FileLinks.normalised("a/b/../../c") == "c")
    #expect(FileLinks.normalised("a//b/") == "a/b")
    #expect(FileLinks.normalised("../a") == nil)
    #expect(FileLinks.normalised("a/..") == nil)
    #expect(FileLinks.normalised("") == nil)
  }
}
