import Foundation
import Testing

@testable import MacsSharedCore

/// The list's Working In column's words (item 102545): `./` below the agent's home, `$/`
/// elsewhere in the microspace, blank at home.
struct WorkingInTests {
  @Test func belowItsHomeIsDotSlash() {
    #expect(WorkingIn.words(package: nil, home: "src", cwd: "src/views") == "./views/")
    #expect(WorkingIn.words(package: nil, home: ".", cwd: "src/views") == "./src/views/", "home at the root")
    #expect(WorkingIn.words(package: nil, home: nil, cwd: nil) == nil)
  }

  @Test func elsewhereInTheMicrospaceIsDollarSlash() {
    #expect(WorkingIn.words(package: nil, home: "src", cwd: "docs/plans") == "$/docs/plans/")
    #expect(WorkingIn.words(package: nil, home: "src", cwd: "srcx") == "$/srcx/", "a sibling sharing the start")
    #expect(WorkingIn.words(package: nil, home: "src/views", cwd: "src") == "$/src/", "above home")
    #expect(WorkingIn.words(package: nil, home: "src", cwd: ".") == "$/", "the root")
  }

  @Test func atHomeOrWithNoHomeIsBlank() {
    #expect(WorkingIn.words(package: nil, home: "src", cwd: "src") == nil)
    #expect(WorkingIn.words(package: nil, home: ".", cwd: nil) == nil, "no working directory yet")
    #expect(WorkingIn.words(package: nil, home: nil, cwd: "docs") == nil, "no home: the row follows it")
    #expect(WorkingIn.words(package: nil, home: "src", cwd: "/etc") == nil, "not in the form")
  }

  @Test func thePackagesFolderIsTheHome() {
    #expect(WorkingIn.words(package: "docs/notes.md.agent", home: "src", cwd: "docs") == nil)
    #expect(WorkingIn.words(package: "docs/notes.md.agent", home: "src", cwd: "docs/a") == "./a/")
    #expect(WorkingIn.words(package: "x.agent", home: "src", cwd: "src") == "./src/", "package at the root")
  }

  // MARK: Cut to fit

  private func fits(_ width: Int) -> (String) -> Bool { { $0.count <= width } }

  @Test func wordsThatFitAreWhole() {
    #expect(WorkingIn.fitted("$/docs/plans/", fits: fits(13)) == "$/docs/plans/")
    #expect(WorkingIn.fitted("$/", fits: fits(0)) == "$/")
  }

  @Test func aLongPathKeepsItsStartAndItsLastFolder() {
    let words = "$/docs/designs/old/plans/"
    #expect(WorkingIn.fitted(words, fits: fits(23)) == "$/docs/designs/…/plans/")
    #expect(WorkingIn.fitted(words, fits: fits(15)) == "$/docs/…/plans/")
    #expect(WorkingIn.fitted(words, fits: fits(10)) == "$/…/plans/")
    #expect(WorkingIn.fitted(words, fits: fits(3)) == "$/…/plans/", "the label cuts the rest")
    #expect(WorkingIn.fitted("./views/", fits: fits(3)) == "./views/", "one folder: nothing to cut")
  }
}
