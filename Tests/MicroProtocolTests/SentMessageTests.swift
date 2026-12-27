import Foundation
import Testing

@testable import MicroProtocol

/// A plain message shows the moment it is sent (item 153645), not when the harness echoes it
/// as an `entry`; the echo replaces that row instead of adding another.
@MainActor
struct SentMessageTests {
  private let prompt = MicaMessage.prompt(percent: 0, provider: "", conversation: "c")

  private func user(_ text: String, seq: Int = 1) -> MicaOutput {
    .message(.entry(MicaRecordEntry(seq: seq, at: "", body: .user(text: text))))
  }

  private func rows(_ transcript: MicaTranscript) -> [MicaTranscript.Content] {
    transcript.entries.map(\.content)
  }

  @Test func aPlainLineShowsAtOnceAndTheEchoReplacesIt() {
    let transcript = MicaTranscript()
    transcript.apply(.message(prompt))
    _ = transcript.submit("hello")
    #expect(rows(transcript).contains(.submission("hello")), "drawn before any output")
    transcript.apply(user("hello"))
    #expect(rows(transcript).filter { $0 == .submission("hello") }.count == 1)
  }

  @Test func theEchoWithAContextCarriesItsChipAfterTheSameRow() {
    let transcript = MicaTranscript()
    transcript.apply(.message(prompt))
    _ = transcript.submit("thicker")
    transcript.apply(user("thicker\n\n[viewer: $/docs/c1.svg]\n[cwd: $/]"))
    let shown = rows(transcript).suffix(2)
    #expect(Array(shown) == [.submission("thicker"), .editorContext("c1.svg")])
    #expect(rows(transcript).filter { $0 == .submission("thicker") }.count == 1)
  }

  @Test func twoSendsOfTheSameTextAreMatchedOldestFirst() {
    let transcript = MicaTranscript()
    transcript.apply(.message(prompt))
    _ = transcript.submit("again")
    transcript.apply(.message(prompt))
    _ = transcript.submit("again")
    transcript.apply(user("again", seq: 1))
    transcript.apply(user("again", seq: 2))
    #expect(rows(transcript).filter { $0 == .submission("again") }.count == 2)
  }

  @Test func theOnesNotEchoedStayPendingAndOthersDrawAsBefore() {
    let transcript = MicaTranscript()
    transcript.apply(.message(prompt))
    _ = transcript.submit("lost")
    #expect(transcript.pendingSubmissionRows.count == 1)
    transcript.apply(user("lost"))
    #expect(transcript.pendingSubmissionRows.isEmpty, "echoed: no longer pending")

    // `/` and `$` lines and empty ones are not pending; a `/` line still shows itself
    transcript.apply(.message(prompt))
    _ = transcript.submit("/provider glm")
    transcript.apply(.message(prompt))
    _ = transcript.submit("$ ls")
    transcript.apply(.message(prompt))
    _ = transcript.submit("")
    #expect(transcript.pendingSubmissionRows.isEmpty)
    #expect(rows(transcript).filter { $0 == .submission("/provider glm") }.count == 1)
    #expect(!rows(transcript).contains(.submission("$ ls")))
  }

  @Test func aRefusedLineLeavesNothingToMatchLater() {
    let transcript = MicaTranscript()
    transcript.apply(.message(prompt))
    _ = transcript.submit("again")
    transcript.refused(.line("again"), message: "busy")
    #expect(rows(transcript).filter { $0 == .submission("again") }.isEmpty)
    #expect(transcript.pendingSubmissionRows.isEmpty)
    transcript.apply(.message(prompt))
    _ = transcript.submit("again")
    transcript.apply(user("again"))
    #expect(rows(transcript).filter { $0 == .submission("again") }.count == 1)
    #expect(transcript.pendingSubmissionRows.isEmpty)
  }

  @Test func aWithdrawnLineGoesAndTheEchoDrawsAFreshRowAfterWhatCameBetween() {
    for origin in [nil, "mail"] as [String?] {
      let transcript = MicaTranscript()
      transcript.apply(.message(prompt))
      _ = transcript.submit("hello")
      transcript.withdrawSentLine(.line("hello"))
      #expect(!rows(transcript).contains(.submission("hello")), "the drawn row is gone")
      #expect(transcript.pendingSubmissionRows.isEmpty)
      transcript.note("the turn that ran")
      var entry = MicaRecordEntry(seq: 1, at: "", body: .user(text: "hello"))
      entry.origin = origin
      transcript.apply(.message(.entry(entry)))
      let all = rows(transcript)
      let ran = all.firstIndex(of: .status("the turn that ran"))
      let echoed = all.firstIndex { row in
        row == .submission("hello") || row == .harnessLine("hello", origin: origin ?? "")
      }
      #expect(ran != nil && echoed != nil && ran! < echoed!, "origin \(origin ?? "none")")
    }
  }

  @Test func withdrawingALineThatIsNotPendingChangesNothing() {
    let transcript = MicaTranscript()
    transcript.apply(.message(prompt))
    _ = transcript.submit("mine")
    let before = rows(transcript)
    transcript.withdrawSentLine(.line("other"))
    transcript.withdrawSentLine(.line("   "))
    transcript.withdrawSentLine(.answer("mine"))
    #expect(rows(transcript) == before)
    #expect(transcript.pendingSubmissionRows.count == 1)
    transcript.apply(user("mine"))
    #expect(rows(transcript).filter { $0 == .submission("mine") }.count == 1, "still claimed")
  }

  @Test func aStatusRowDrawnBeforeTheEchoStaysBelowTheSentRow() {
    let transcript = MicaTranscript()
    transcript.apply(.message(prompt))
    _ = transcript.submit("go")
    transcript.note("working")
    transcript.apply(user("go"))
    let all = rows(transcript)
    #expect(all.filter { $0 == .submission("go") }.count == 1)
    let sent = all.firstIndex(of: .submission("go"))
    let status = all.firstIndex(of: .status("working"))
    #expect(sent != nil && status != nil && sent! < status!)
  }

  @Test func aSessionStartAbandonsPendingLines() {
    let transcript = MicaTranscript()
    transcript.apply(.message(prompt))
    _ = transcript.submit("old")
    transcript.started()
    #expect(transcript.pendingSubmissionRows.count == 1, "still listed")
    transcript.apply(user("old"))
    #expect(rows(transcript).filter { $0 == .submission("old") }.count == 2, "not claimed")
  }

  @Test func aMessageThatDidNotComeFromThePendingLineIsDrawnAsItsOwnRow() {
    let transcript = MicaTranscript()
    transcript.apply(.message(prompt))
    _ = transcript.submit("mine")
    transcript.apply(user("from another viewer"))
    #expect(rows(transcript).contains(.submission("from another viewer")))
    #expect(transcript.pendingSubmissionRows.count == 1)
  }
}
