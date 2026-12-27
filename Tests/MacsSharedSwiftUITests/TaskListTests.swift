import MacsSharedCore
import Testing

@testable import MacsShared
@testable import MacsSharedSwiftUI

/// Task list items: each marker's state, the text with the mark taken off, the unknown
/// marker left as written, and how the list draws each state.
struct TaskListTests {
  typealias Item = MarkdownBlock.Kind.Item
  typealias TaskState = MarkdownBlock.Kind.TaskState

  private func items(_ markdown: String) -> [Item] {
    for block in MarkdownBlocks.parse(markdown) {
      switch block.kind {
      case .bulletList(let items), .numberedList(let items): return items
      default: continue
      }
    }
    return []
  }

  private func text(_ item: Item) -> String { item.runs.map(\.text).joined() }

  // MARK: Parsing

  @Test func eachMarkerIsItsState() {
    let parsed = items(
      """
      - [ ] open
      - [x] done
      - [X] done too
      - [-] dropped
      - [~] also dropped
      - [/] under way
      - [>] also under way
      - plain
      """)
    #expect(
      parsed.map(\.task) == [
        .open, .done, .done, .cancelled, .cancelled, .inProgress, .inProgress, nil,
      ])
    #expect(
      parsed.map(text) == [
        "open", "done", "done too", "dropped", "also dropped", "under way", "also under way",
        "plain",
      ])
  }

  @Test func anUnknownMarkerStaysAsWritten() {
    let parsed = items("- [?] not sure\n- [ab] two letters\n- [-]no space")
    #expect(parsed.map(\.task) == [nil, nil, nil])
    #expect(parsed.map(text) == ["[?] not sure", "[ab] two letters", "[-]no space"])
  }

  @Test func theMarkKeepsTheItemsStyling() {
    let parsed = items("- [/] **bold** and `code`")
    #expect(parsed.first?.task == .inProgress)
    #expect(parsed.first?.runs.first == .init(text: "bold", bold: true))
    #expect(parsed.first?.runs.last == .init(text: "code", inlineCode: true))
  }

  @Test func anItemWithOnlyAMarkIsATaskWithNoText() {
    let parsed = items("- [-]")
    #expect(parsed.first?.task == .cancelled)
    #expect(parsed.first.map(text) == "")
  }

  @Test func aTickedOrEmptyBoxAloneIsATaskWithNoText() {
    let parsed = items("- [x]\n- [ ]")
    #expect(parsed.map(\.task) == [.done, .open])
    #expect(parsed.map(text) == ["", ""])
  }

  @Test func twoSpacesInTheBracketsIsNotAMark() {
    let parsed = items("- [  ] two spaces")
    #expect(parsed.first?.task == nil)
    #expect(parsed.first.map(text) == "[  ] two spaces")
  }

  @Test func anItemThatStartsWithALinkIsNotATask() {
    let parsed = items("- [a](u) then text")
    #expect(parsed.first?.task == nil)
    #expect(parsed.first?.runs.first == .init(text: "a", linkDestination: "u"))
  }

  @Test func aLinkAfterTheMarkIsKept() {
    let parsed = items("- [-] [link](u)")
    #expect(parsed.first?.task == .cancelled)
    #expect(parsed.first?.runs == [.init(text: "link", linkDestination: "u")])
  }

  @Test func anEscapedMarkIsAMarkToo() {
    let parsed = items("- \\[-\\] escaped")
    #expect(parsed.first?.task == .cancelled)
    #expect(parsed.first.map(text) == "escaped")
  }

  @Test func aNumberedMarkerStaysGreyAndABulletMarkTakesTheTaskTone() {
    let tone = TranscriptBlockView.markerTone
    #expect(tone(TranscriptBlockView.taskMark(.inProgress), .inProgress) == .accent)
    #expect(tone("2.", .inProgress) == .secondary)
    #expect(tone("•", nil) == .secondary)
  }

  @Test func aNumberedListTakesMarksToo() {
    let parsed = items("1. [/] first\n2. [-] second\n3. [x] third")
    #expect(parsed.map(\.task) == [.inProgress, .cancelled, .done])
  }

  @Test func aNestedTaskIsParsedToo() {
    let parsed = items("- [ ] parent\n  - [-] child")
    guard case .bulletList(let nested)? = parsed.first?.nested.first?.kind else {
      Issue.record("no nested list")
      return
    }
    #expect(nested.map(\.task) == [.cancelled])
    #expect(nested.map(text) == ["child"])
  }

  @Test func theTwoStateViewStillAnswers() {
    let parsed = items("- [x] a\n- [ ] b\n- [-] c\n- [/] d\n- e")
    #expect(parsed.map(\.checked) == [true, false, false, false, nil])
    #expect(Item(runs: [], checked: true).task == .done)
    #expect(Item(runs: [], checked: false).task == .open)
    #expect(Item(runs: [], checked: true, task: .cancelled).task == .cancelled)
    var item = Item(runs: [])
    item.checked = true
    #expect(item.task == .done)
    item.checked = nil
    #expect(item.task == nil)
  }

  @Test func theMarkerCharacters() {
    #expect(TaskState(marker: " ") == .open)
    #expect(TaskState(marker: "x") == .done)
    #expect(TaskState(marker: "-") == .cancelled)
    #expect(TaskState(marker: "~") == .cancelled)
    #expect(TaskState(marker: "/") == .inProgress)
    #expect(TaskState(marker: ">") == .inProgress)
    #expect(TaskState(marker: "?") == nil)
    #expect([TaskState.done, .cancelled].allSatisfy { $0.isFinished })
    #expect([TaskState.open, .inProgress].allSatisfy { !$0.isFinished })
  }

  @Test func aStateWritesTheMarkerItWasReadFrom() {
    for state in [TaskState.open, .done, .cancelled, .inProgress] {
      #expect(TaskState(marker: state.marker) == state)
    }
  }

  // MARK: Speaking

  @Test func eachStateHasItsOwnWords() {
    let words = [TaskState.open, .done, .cancelled, .inProgress].map(\.spoken)
    #expect(words == ["to do", "done", "cancelled", "in progress"])
  }

  @Test func aMarkerIsLabelledWithTheStateInWords() {
    let label = TranscriptBlockView.markerLabel
    #expect(label(TranscriptBlockView.taskMark(.done), .done) == "done")
    #expect(label(TranscriptBlockView.taskMark(.inProgress), .inProgress) == "in progress")
    #expect(label("2.", .cancelled) == "2. cancelled")
    #expect(label("•", nil) == "•")
    #expect(label("3.", nil) == "3.")
  }

  // MARK: Drawing

  @Test func bulletedRowsCarryTheMarkAndTheStruckItem() {
    let rows = TranscriptBlockView.bulleted(items("- [x] a\n- [/] b\n- c"))
    #expect(
      rows.map(\.marker) == [
        TranscriptBlockView.taskMark(.done), TranscriptBlockView.taskMark(.inProgress), "•",
      ])
    #expect(rows.map { $0.item.runs.allSatisfy { $0.strikethrough } } == [true, false, false])
  }

  @Test func eachStateHasItsOwnMark() {
    let marks = [TaskState.open, .done, .cancelled, .inProgress].map(TranscriptBlockView.taskMark)
    #expect(Set(marks).count == marks.count)
    #expect(TranscriptBlockView.bulletMarker(Item(runs: [])) == "•")
    #expect(
      TranscriptBlockView.bulletMarker(Item(runs: [], task: .inProgress))
        == TranscriptBlockView.taskMark(.inProgress))
  }

  @Test func onlyTheOneUnderWayIsInTheAccent() {
    #expect(TranscriptBlockView.taskTone(.inProgress) == .accent)
    #expect(TranscriptBlockView.taskTone(.open) == .secondary)
    #expect(TranscriptBlockView.taskTone(.done) == .secondary)
    #expect(TranscriptBlockView.taskTone(nil) == .secondary)
  }

  @Test func doneAndCancelledItemsAreStruckThrough() {
    func struck(_ task: TaskState?) -> Bool? {
      TranscriptBlockView.struck(Item(runs: [.init(text: "a"), .init(text: "b")], task: task))
        .runs.map(\.strikethrough).reduce(true) { $0 && $1 }
    }
    #expect(struck(.done) == true)
    #expect(struck(.cancelled) == true)
    #expect(struck(.open) == false)
    #expect(struck(.inProgress) == false)
    #expect(struck(nil) == false)
  }

  @Test func aNumberedItemKeepsItsNumberAndLeadsTheTextWithTheMark() {
    let rows = TranscriptBlockView.numbered(items("1. [/] first\n2. [-] second\n3. plain"))
    #expect(rows.map(\.marker) == ["1.", "2.", "3."])
    #expect(rows[0].item.runs.first?.text == TranscriptBlockView.taskMark(.inProgress) + " ")
    #expect(rows[0].item.runs.first?.strikethrough == false)
    #expect(rows[1].item.runs.first?.strikethrough == false, "the mark itself is not struck")
    #expect(rows[1].item.runs.dropFirst().allSatisfy { $0.strikethrough })
    #expect(rows[2].item.runs.map(\.text) == ["plain"])
  }
}
