import Foundation
import MicroProtocol
import Testing

@testable import EditorCore

/// Find (v1.95.0): the patterns, the replacement templates, the moves, the keys.
@MainActor
struct EditorFindTests {
  // MARK: - The engine

  private func matches(_ query: String, in text: String, _ options: EditorFindOptions = .init())
    throws -> [String]
  {
    let regex = try EditorFindEngine.compile(query, options).get()
    let ns = text as NSString
    return EditorFindEngine.search(regex, in: text, deadline: .distantFuture).ranges.map {
      ns.substring(with: $0)
    }
  }

  @Test func plainTextIsEscapedAndCaseIsIgnoredUnlessMatched() throws {
    #expect(try matches("a.b", in: "a.b axb A.B") == ["a.b", "A.B"])
    #expect(try matches("a.b", in: "a.b axb A.B", .init(matchCase: true)) == ["a.b"])
  }

  @Test func wholeWordsOnly() throws {
    #expect(try matches("cat", in: "cat concat cats cat.", .init(wholeWord: true)) == ["cat", "cat"])
  }

  @Test func regexWithGroupsAndBackreferences() throws {
    #expect(try matches(#"(\w)\1"#, in: "book keeper abc", .init(regex: true)) == ["oo", "ee"])
    #expect(try matches(#"(?<w>\w+) \k<w>"#, in: "the the end", .init(regex: true)) == ["the the"])
  }

  @Test func anInvalidPatternSaysSo() {
    guard case .failure(let error) = EditorFindEngine.compile("(a", .init(regex: true)) else {
      Issue.record("an unclosed group compiled")
      return
    }
    #expect(error.message.hasPrefix("Not a valid regular expression"))
  }

  @Test func emptyMatchesAreNotMatches() throws {
    #expect(try matches("x*", in: "axxb", .init(regex: true)) == ["xx"])
  }

  @Test func thePositionsAreLinesDownTheText() throws {
    let regex = try EditorFindEngine.compile("x", .init()).get()
    let result = EditorFindEngine.search(regex, in: "x\n\nx\n", deadline: .distantFuture)
    #expect(result.positions == [0, 0.5])
  }

  @Test func aSearchPastItsTimeStopsWithWhatItHas() throws {
    let regex = try EditorFindEngine.compile("a", .init()).get()
    let text = String(repeating: "a", count: 10_000)
    let result = EditorFindEngine.search(regex, in: text, deadline: .distantPast)
    #expect(!result.isComplete)
    #expect(result.ranges.count < 10_000)
  }

  // MARK: - Replacement templates

  private func replaced(_ query: String, _ template: String, in text: String) throws -> String {
    let regex = try EditorFindEngine.compile(query, .init(regex: true)).get()
    let replacement = try EditorReplacement.parse(
      template, groups: regex.numberOfCaptureGroups,
      names: EditorFindEngine.groupNames(in: query)
    ).get()
    let ns = text as NSString
    let match = try #require(regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)))
    return replacement.render(match, in: ns)
  }

  @Test func groupsByBackslashAndDollar() throws {
    #expect(try replaced(#"(\w+)=(\w+)"#, #"\2=$1"#, in: "a=b") == "b=a")
    #expect(try replaced(#"(\w+)=(\w+)"#, #"[\0|$0]"#, in: "a=b") == "[a=b|a=b]")
    #expect(try replaced(#"(?<k>\w+)=(?<v>\w+)"#, #"${v}:${k}"#, in: "a=b") == "b:a")
  }

  @Test func escapesInTheReplacement() throws {
    #expect(try replaced("x", #"1\n2\t3\$4\\5"#, in: "x") == "1\n2\t3$4\\5")
    #expect(try replaced("x", "$ and $", in: "x") == "$ and $", "a lone $ is a dollar")
  }

  @Test func aMissingGroupIsAnError() {
    #expect(throws: EditorFindError.self) {
      try EditorReplacement.parse(#"\2"#, groups: 1, names: []).get()
    }
    #expect(throws: EditorFindError.self) {
      try EditorReplacement.parse(#"${name}"#, groups: 1, names: ["other"]).get()
    }
  }

  @Test func theGroupNamesComeFromThePattern() {
    #expect(EditorFindEngine.groupNames(in: #"(?<a>x)(y)(?<b2>z)"#) == ["a", "b2"])
  }

  // MARK: - Find over a text

  final class FakeText {
    var string: String
    var selection = NSRange(location: 0, length: 0)
    var highlighted: [NSRange] = []
    var current: NSRange?
    var editable = true
    var undoNames: [String] = []

    init(_ string: String) { self.string = string }

    var text: EditorFind.Text {
      .init(
        string: { self.string },
        selection: { self.selection },
        select: { self.selection = $0 },
        highlight: { matches, _, current in
          self.highlighted = matches
          self.current = current
        },
        replace: { range, text, name in
          guard self.editable else { return false }
          self.string = (self.string as NSString).replacingCharacters(in: range, with: text)
          self.undoNames.append(name)
          return true
        },
        canEdit: { self.editable },
        focusText: {})
    }
  }

  /// The app's shared find text, as a box: the Mac's is the system find pasteboard, the
  /// phone's none.
  final class FakeShared {
    var string: String?

    var shared: EditorFind.SharedFind {
      .init(read: { self.string }, write: { self.string = $0 })
    }
  }

  private func find(_ string: String, shared: FakeShared = FakeShared()) -> (EditorFind, FakeText) {
    let fake = FakeText(string)
    let find = EditorFind()
    find.text = fake.text
    find.sharedFind = shared.shared
    return (find, fake)
  }

  @Test func typingFindsLiveFromTheCursorAndCounts() async {
    let (find, fake) = find("one two one two one")
    fake.selection = NSRange(location: 5, length: 0)
    find.show()
    find.query = "one"
    await find.settled()
    #expect(find.matches.count == 3)
    #expect(fake.selection == NSRange(location: 8, length: 3), "the first after the cursor")
    #expect(find.status == "2 of 3")
    #expect(fake.highlighted.count == 3)
    #expect(fake.current == NSRange(location: 8, length: 3))
  }

  @Test func nextAndPreviousWrapWithASign() async {
    let (find, fake) = find("ab ab")
    find.show()
    find.query = "ab"
    await find.settled()
    #expect(find.status == "1 of 2")
    await find.next()
    #expect(fake.selection == NSRange(location: 3, length: 2))
    #expect(find.wraps == 0)
    await find.next()
    #expect(fake.selection == NSRange(location: 0, length: 2), "round to the first")
    #expect(find.wraps == 1)
    await find.previous()
    #expect(fake.selection == NSRange(location: 3, length: 2), "back round to the last")
    #expect(find.wraps == 2)
  }

  @Test func anInvalidPatternKeepsTheLastGoodMatches() async {
    let (find, _) = find("a(b a(b")
    find.show()
    find.options.regex = true
    find.query = "a"
    await find.settled()
    #expect(find.matches.count == 2)
    find.query = "a("
    await find.settled()
    #expect(find.error != nil)
    #expect(find.matches.count == 2, "the last good highlights stay")
    find.query = #"a\("#
    await find.settled()
    #expect(find.error == nil)
    #expect(find.matches.count == 2)
  }

  @Test func theTogglesSearchAgain() async {
    let (find, _) = find("Cat cat")
    find.show()
    find.query = "cat"
    await find.settled()
    #expect(find.matches.count == 2)
    find.toggleMatchCase()
    await find.settled()
    #expect(find.matches.count == 1)
  }

  @Test func useSelectionForFindEscapesForARegexAndSharesIt() async {
    let shared = FakeShared()
    let (find, fake) = find("a.b a.b", shared: shared)
    fake.selection = NSRange(location: 0, length: 3)
    find.options.regex = true
    find.useSelectionForFind()
    #expect(find.query == #"a\.b"#)
    #expect(shared.string == "a.b", "the text, not the pattern")
  }

  @Test func noSharedFindStillUsesTheSelection() async {
    let (find, fake) = find("a.b a.b")
    find.sharedFind = nil
    fake.selection = NSRange(location: 0, length: 3)
    find.options.regex = true
    find.useSelectionForFind()
    #expect(find.query == #"a\.b"#)
  }

  @Test func commandGWithTheBarClosedUsesTheSharedFind() async {
    let shared = FakeShared()
    shared.string = "foo"
    let (find, fake) = find("x foo y foo", shared: shared)
    await find.next()
    #expect(!find.isShown)
    #expect(fake.selection == NSRange(location: 2, length: 3))
    await find.next()
    #expect(fake.selection == NSRange(location: 8, length: 3))
  }

  @Test func useSelectionForReplaceEscapesForATemplate() {
    let (find, fake) = find(#"a$1\b"#)
    fake.selection = NSRange(location: 0, length: 5)
    find.options.regex = true
    find.useSelectionForReplace()
    #expect(find.replacement == #"a\$1\\b"#)
    #expect(find.isReplacing)
  }

  @Test func replaceTakesTheCurrentMatchAndMovesOn() async {
    let (find, fake) = find("k1=v1; k2=v2")
    find.show(replace: true)
    find.options.regex = true
    find.query = #"(\w+)=(\w+)"#
    find.replacement = "$2=$1"
    await find.settled()
    #expect(find.status == "1 of 2")
    await find.replaceCurrent()
    #expect(fake.string == "v1=k1; k2=v2")
    #expect(fake.selection == NSRange(location: 7, length: 5), "on to the next")
    #expect(fake.undoNames == ["Replace"])
  }

  @Test func replaceAllIsOneEdit() async {
    let (find, fake) = find("a-b c-d e")
    find.show(replace: true)
    find.options.regex = true
    find.query = #"(\w)-(\w)"#
    find.replacement = #"\2\t\1"#
    await find.settled()
    #expect(await find.replaceAll() == 2)
    #expect(fake.string == "b\ta d\tc e")
    #expect(fake.undoNames == ["Replace All"])
  }

  @Test func aMissingGroupBlocksReplacing() async {
    let (find, fake) = find("ab")
    find.show(replace: true)
    find.options.regex = true
    find.query = "(a)"
    find.replacement = #"\3"#
    await find.settled()
    #expect(find.replacementError?.contains("No group 3") == true)
    await find.replaceAll()
    #expect(fake.string == "ab")
  }

  @Test func aReaderFindsButNeverReplaces() async {
    let (find, fake) = find("ab")
    fake.editable = false
    find.show(replace: true)
    #expect(!find.isReplacing)
    find.query = "a"
    await find.settled()
    await find.replaceAll()
    #expect(fake.string == "ab")
  }

  @Test func editsSearchAgainWithoutMovingTheSelection() async {
    let (find, fake) = find("ab")
    find.show()
    find.query = "a"
    await find.settled()
    fake.string = "ab ab"
    fake.selection = NSRange(location: 5, length: 0)
    find.textChanged()
    await find.settled()
    #expect(find.matches.count == 2)
    #expect(fake.selection == NSRange(location: 5, length: 0))
    #expect(find.status == "2 matches")
  }

  @Test func closingClearsTheHighlights() async {
    let (find, fake) = find("ab")
    find.show()
    find.query = "a"
    await find.settled()
    find.hide()
    #expect(fake.highlighted.isEmpty)
  }

}
