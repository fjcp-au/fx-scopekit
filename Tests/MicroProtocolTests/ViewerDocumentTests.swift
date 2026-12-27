import Foundation
import Testing

@testable import MicroProtocol

/// A viewer's document as a front end holds it: the state, the reading, and the files
/// it links to, from the frames down; refreshes and resource requests up.
@MainActor
struct ViewerDocumentTests {
  private final class Sent { var frames: [ViewerInput] = [] }

  private func document() -> (ViewerDocument, Sent) {
    let sent = Sent()
    let document = ViewerDocument(prefix: "t")
    document.send = { sent.frames.append($0) }
    return (document, sent)
  }

  private func content(_ text: String, seq: Int = 1, type: String = Viewer.markdown) -> ViewerEvent
  {
    .content(
      ViewerContentChunk(
        seq: seq, path: "docs/a.md", mediaType: type, size: text.utf8.count, sha256: "h\(seq)",
        data: Data(text.utf8)))
  }

  private func requestID(_ frame: ViewerInput?) -> String? {
    if case .resourceRequest(let id, _, _) = frame { return id }
    return nil
  }

  @Test func theStateThenTheContentMakeAReading() {
    let (document, _) = document()
    #expect(document.state == nil)
    document.take(.state(.ok))
    #expect(document.state == .ok)
    #expect(document.file == nil, "not until its last chunk")
    document.take(content("# A"))
    #expect(document.file?.seq == 1)
    #expect(document.file?.format == .markdown)
  }

  @Test func eachNewReadingRaisesTheReadingCountEvenAtTheSameSeq() {
    let (document, _) = document()
    document.take(.state(.ok))
    #expect(document.reading == 0)
    document.take(content("# A", seq: 1))
    #expect(document.reading == 1)
    document.take(content("# B", seq: 1))
    #expect(document.reading == 2, "same seq, new data: a restarted viewer begins at 1 again")
  }

  @Test func anEchoOfTheReadingHeldDoesntRaiseTheCount() {
    let (document, _) = document()
    document.take(.state(.ok))
    document.take(content("# A"))
    document.take(content("# A"))
    #expect(document.reading == 1)
  }

  @Test func aStateThatIsntOkClearsTheReadingAndKeepsItsDetail() {
    let (document, _) = document()
    document.take(.state(.ok))
    document.take(content("# A"))
    document.take(.state(.tooLarge, detail: ViewerDetail(size: 60_000_000, cap: 50_000_000)))
    #expect(document.file == nil)
    #expect(document.state == .tooLarge)
    #expect(document.detail.size == 60_000_000)
    document.take(.state(.ok))
    document.take(content("# B", seq: 2))
    #expect(document.file?.seq == 2)
    #expect(document.detail == ViewerDetail())
  }

  @Test func aRefreshIsTaggedAndItsSameReadingRedrawsNothing() {
    let (document, sent) = document()
    document.take(content("# A"))
    let before = document.file
    document.refresh()
    guard case .refresh(let tag) = sent.frames.last else {
      Issue.record("no refresh sent")
      return
    }
    #expect(tag == "t-1")
    document.take(.state(.ok, tag: tag))
    document.take(content("# A"))
    #expect(document.file == before)
  }

  @Test func aLinkedFileIsAskedForOnceAndKeptForTheReading() {
    let (document, sent) = document()
    document.take(content("![x](img/x.png)"))
    var answers: [ViewerDocument.ResourceResult] = []
    document.resource("img/x.png") { answers.append($0) }
    document.resource("img/x.png") { answers.append($0) }
    #expect(sent.frames.count == 1, "one request for two askers")
    guard case .resourceRequest(let id, let path, let tag) = sent.frames[0] else {
      Issue.record("no request sent")
      return
    }
    #expect(path == "img/x.png")
    #expect(tag?.isEmpty == false, "tagged, so the answer comes only here")
    document.take(
      .resource(
        ViewerResourceChunk(
          id: id, path: path, mediaType: Viewer.png, chunk: 0, chunks: 2, data: Data([1]))))
    #expect(answers.isEmpty)
    document.take(
      .resource(
        ViewerResourceChunk(
          id: id, path: path, mediaType: Viewer.png, chunk: 1, chunks: 2, data: Data([2]))))
    #expect(answers.count == 2)
    #expect(try! answers[0].get().data == Data([1, 2]))

    document.resource("img/x.png") { answers.append($0) }
    #expect(answers.count == 3, "from the reading's own")
    #expect(sent.frames.count == 1)
  }

  @Test func aFailedLinkedFileSaysWhy() {
    let (document, sent) = document()
    document.take(content("x"))
    var answer: ViewerDocument.ResourceResult?
    document.resource("../secret.txt") { answer = $0 }
    let id = requestID(sent.frames.last) ?? "?"
    document.take(.resourceFailed(id: id, reason: .refused, detail: ViewerDetail(rule: "deny ../")))
    #expect(answer == .failure(.init(reason: .refused, detail: ViewerDetail(rule: "deny ../"))))
  }

  @Test func aNewReadingAsksForItsLinkedFilesAfresh() {
    let (document, sent) = document()
    document.take(content("one"))
    var old: [ViewerDocument.ResourceResult] = []
    document.resource("a.css") { old.append($0) }
    let first = requestID(sent.frames.last) ?? "?"

    document.take(content("two", seq: 2))
    var new: [ViewerDocument.ResourceResult] = []
    document.resource("a.css") { new.append($0) }
    let second = requestID(sent.frames.last) ?? "?"
    #expect(first != second, "the open request is the old reading's: a new one is made")

    // The old request's answer reaches its asker, and isn't kept for the new reading.
    document.take(
      .resource(
        ViewerResourceChunk(id: first, path: "a.css", mediaType: "text/css", data: Data("old".utf8))
      ))
    #expect(old.count == 1)
    #expect(new.isEmpty)
    document.take(
      .resource(
        ViewerResourceChunk(
          id: second, path: "a.css", mediaType: "text/css", data: Data("new".utf8))))
    #expect(try! new[0].get().data == Data("new".utf8))
    var kept: ViewerDocument.ResourceResult?
    document.resource("a.css") { kept = $0 }
    #expect(try! kept?.get().data == Data("new".utf8))
  }

  @Test func anUnansweredRequestIsGivenUpOn() async {
    let (document, _) = document()
    document.resourceTimeout = .milliseconds(20)
    document.take(content("x"))
    let answer = await document.resource("slow.png")
    #expect(answer == nil)
  }

  @Test func withNoSessionARequestFailsAtOnce() {
    let document = ViewerDocument(prefix: "t")
    var answer: ViewerDocument.ResourceResult?
    document.resource("a.png") { answer = $0 }
    #expect(answer == .failure(.init(reason: .error)))
  }

  @Test func aFailedSessionFailsEveryOpenRequest() {
    let (document, _) = document()
    document.take(content("x"))
    var answer: ViewerDocument.ResourceResult?
    document.resource("a.png") { answer = $0 }
    document.fail("the harness has gone")
    #expect(document.failure == "the harness has gone")
    #expect(
      answer
        == .failure(.init(reason: .error, detail: ViewerDetail(message: "the harness has gone"))))
  }

  // MARK: Wiki links

  private func linkID(_ frame: ViewerInput?) -> String? {
    if case .linkRequest(let id, _, _) = frame { return id }
    return nil
  }

  @Test func theLinkFramesAreOnTheWire() {
    #expect(
      ViewerInput.linkRequest(id: "w1", target: "z/AAA.md", tag: "c2").wireLine
        == #"{"id":"w1","tag":"c2","target":"z/AAA.md","type":"viewer-link-request"}"#)
    #expect(
      ViewerEvent(
        line: #"{"type":"viewer-link","id":"w1","target":"z/AAA.md","path":"x/y/z/AAA.md","tag":"c2"}"#
      ) == .link(id: "w1", target: "z/AAA.md", answer: .file("x/y/z/AAA.md"), tag: "c2"))
    #expect(
      ViewerEvent(line: #"{"type":"viewer-link","id":"w2","target":"A.md","matches":["a/A.md","b/A.md"]}"#)
        == .link(id: "w2", target: "A.md", answer: .ambiguous(["a/A.md", "b/A.md"])))
    #expect(
      ViewerEvent(line: #"{"type":"viewer-link","id":"w3","target":"nope"}"#)
        == .link(id: "w3", target: "nope", answer: .missing))
    #expect(ViewerEvent(line: #"{"type":"viewer-link","target":"x"}"#) == .unknown(type: "viewer-link"))
  }

  @Test func aWikiLinkIsAskedOnceAndKeptForTheReading() {
    let (document, sent) = document()
    document.take(content("x"))
    var answers: [WikiAnswer] = []
    document.wikiLink("AAA.md") { answers.append($0) }
    document.wikiLink("AAA.md") { answers.append($0) }
    #expect(sent.frames.count == 1, "one request per target")
    #expect(document.wikiAnswer("AAA.md") == nil)
    document.take(.link(id: linkID(sent.frames.first) ?? "", target: "AAA.md", answer: .file("a/AAA.md")))
    #expect(answers == [.file("a/AAA.md"), .file("a/AAA.md")])
    #expect(document.wikiAnswer("AAA.md") == .file("a/AAA.md"))
    document.wikiLink("AAA.md") { answers.append($0) }
    #expect(sent.frames.count == 1, "the answer is held")
  }

  @Test func aNewReadingAsksWikiLinksAfresh() {
    let (document, sent) = document()
    document.take(content("x"))
    document.wikiLink("A.md") { _ in }
    document.take(.link(id: linkID(sent.frames.first) ?? "", target: "A.md", answer: .missing))
    document.take(content("y", seq: 2))
    #expect(document.wikiAnswer("A.md") == nil)
    document.wikiLink("A.md") { _ in }
    #expect(sent.frames.count == 2)
  }

  @Test func anAnswerForAnEarlierReadingIsDeliveredButNotKept() {
    let (document, sent) = document()
    document.take(content("x"))
    var answer: WikiAnswer?
    document.wikiLink("A.md") { answer = $0 }
    document.take(content("y", seq: 2))
    document.take(.link(id: linkID(sent.frames.first) ?? "", target: "A.md", answer: .missing))
    #expect(answer == .missing)
    #expect(document.wikiAnswer("A.md") == nil)
  }

  @Test func anUnansweredWikiLinkEndsUnanswered() async {
    let (document, _) = document()
    document.resourceTimeout = .milliseconds(20)
    document.take(content("x"))
    #expect(await document.wikiLink("slow.md") == .unanswered)
    #expect(document.wikiAnswer("slow.md") == .unanswered)
  }

  @Test func withNoSessionAWikiLinkIsUnanswered() {
    let document = ViewerDocument(prefix: "t")
    var answer: WikiAnswer?
    document.wikiLink("a.md") { answer = $0 }
    #expect(answer == .unanswered)
  }

  @Test func aRefusedLinkRequestAnswersUnansweredAndFailsNothing() {
    let (document, sent) = document()
    document.take(content("x"))
    var wiki: WikiAnswer?
    var picture: ViewerDocument.ResourceResult?
    document.resource("a.png") { picture = $0 }
    document.wikiLink("A.md") { wiki = $0 }
    let request = sent.frames.last!
    document.refused(request, message: "unknown input type")
    #expect(wiki == .unanswered)
    #expect(document.wikiAnswer("A.md") == .unanswered)
    #expect(document.failure == nil)
    #expect(picture == nil, "a picture request is still open")
  }

  @Test func aRefusedRefreshStillFails() {
    let (document, _) = document()
    document.refused(.refresh(tag: "t"), message: "gone")
    #expect(document.failure == "gone")
  }

  @Test func theSentencesSayWhatIsWrong() {
    #expect(WikiAnswer.missing.problem(target: "x") == "No file in this microspace ends with \u{201C}x\u{201D}.")
    #expect(
      WikiAnswer.ambiguous(["a/x", "b/x", "c/x"]).problem(target: "x")
        == "3 files end with \u{201C}x\u{201D}: a/x, b/x, c/x. Write more of the path, or start it with $/.")
    #expect(WikiAnswer.file("a").problem(target: "a") == nil)
    #expect(WikiAnswer.unanswered.problem(target: "a") == nil)
  }

  @Test func theFixturesFramesMakeADocument() throws {
    let text = try String(contentsOf: WireTests.fixture("v2/viewer.jsonl"), encoding: .utf8)
    let (document, _) = document()
    var states: [ViewerState] = []
    var readings: [Int] = []
    for line in text.split(separator: "\n") {
      guard let object = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
        object["dir"] as? String == "down", let wire = object["wire"] as? [String: Any],
        let event = ViewerEvent(object: wire)
      else { continue }
      document.take(event)
      if let state = document.state, states.last != state { states.append(state) }
      if let seq = document.file?.seq, readings.last != seq { readings.append(seq) }
    }
    #expect(states.first == .ok)
    #expect(readings.first == 1)
    #expect(readings == readings.sorted(), "each reading newer than the last")
  }
}
