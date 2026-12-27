#if canImport(Observation)
  import Foundation
  import Testing

  @testable import MicroProtocol

  /// The front end's model of one editor session, driven through the fixture's frames:
  /// the writer's own steps confirmed, a stale step resynced, a change from the disk
  /// applied in place, a merge resolved, the roles, and what the row's mark reads.
  @MainActor
  struct EditorDocumentTests {
    /// A document with what it sends, and what it was told to apply.
    final class Probe {
      var sent: [EditorInput] = []
      var applied: [[EditorChange]] = []
      var replaced: [String] = []
    }

    private func document() -> (EditorDocument, Probe) {
      let document = EditorDocument(prefix: "t")
      let probe = Probe()
      document.send = { probe.sent.append($0) }
      document.onChanges = { probe.applied.append($0) }
      document.onReplaced = { probe.replaced.append($0) }
      return (document, probe)
    }

    private func take(_ document: EditorDocument, _ json: String) throws {
      document.take(try #require(EditorEvent(line: json)))
    }

    private static let opening = [
      #"{"type":"editor-state","state":"ok","rev":1,"saved_rev":1}"#,
      #"{"type":"editor-role","role":"writer"}"#,
      ##"{"type":"editor-content","rev":1,"path":"docs/notes.md","media_type":"text/markdown","length":8,"size":8,"sha256":"aa","modified":"2026-11-12T23:40:00+11:00","chunk":0,"chunks":1,"data":"# Notes\n"}"##,
    ]

    private func opened() throws -> (EditorDocument, Probe) {
      let (document, probe) = document()
      for line in Self.opening { try take(document, line) }
      return (document, probe)
    }

    @Test func openingAsTheWriter() throws {
      let (document, probe) = try opened()
      #expect(document.isWriter)
      #expect(document.canEdit)
      #expect(document.text == "# Notes\n")
      #expect(document.rev == 1)
      #expect(!document.isUnsaved)
      #expect(document.name == "notes.md")
      #expect(probe.replaced == ["# Notes\n"])
    }

    @Test func theWritersOwnStepsAreConfirmedNotAppliedTwice() throws {
      let (document, probe) = try opened()
      #expect(document.edit([EditorChange(from: 8, to: 8, text: "Hello, wörld 👋\n")]))
      #expect(document.isUnsaved, "the row's dot, at once")
      #expect(document.expectedRev == 2)
      #expect(
        document.edit([EditorChange(from: 15, to: 20, text: "world"), EditorChange(from: 20, to: 23)]))
      #expect(document.text == "# Notes\nHello, world\n")
      #expect(document.unconfirmed == [1, 2])
      guard case .edit(let base, _, _, let tag) = probe.sent.last else {
        Issue.record("no edit sent")
        return
      }
      #expect(base == 2)
      #expect(tag?.hasPrefix("t-") == true)
      try take(
        document,
        #"{"type":"editor-changes","rev":2,"base_rev":1,"changes":[{"from":8,"to":8,"text":"Hello, wörld 👋\n"}],"origin":"writer"}"#
      )
      try take(
        document,
        #"{"type":"editor-changes","rev":3,"base_rev":2,"changes":[{"from":15,"to":20,"text":"world"},{"from":20,"to":23,"text":""}],"origin":"writer"}"#
      )
      #expect(probe.applied.isEmpty, "its own steps are already in the text")
      #expect(document.text == "# Notes\nHello, world\n")
      #expect(document.rev == 3)
      #expect(document.unconfirmed.isEmpty)
      #expect(document.isUnsaved)
      try take(document, #"{"type":"editor-saved","rev":3,"sha256":"bb","modified":"m"}"#)
      #expect(!document.isUnsaved)
    }

    @Test func aChangeFromTheDiskIsAppliedInPlace() throws {
      let (document, probe) = try opened()
      try take(
        document,
        #"{"type":"editor-changes","rev":2,"base_rev":1,"changes":[{"from":8,"to":8,"text":"Agent line.\n"}],"origin":"disk"}"#
      )
      #expect(document.text == "# Notes\nAgent line.\n")
      #expect(probe.applied == [[EditorChange(from: 8, to: 8, text: "Agent line.\n")]])
      #expect(probe.replaced.count == 1, "no reload of the whole text: the cursor stays")
      #expect(document.rev == 2)
    }

    /// The fixture's race: the writer typed against rev 3 while the disk made rev 4.
    /// The disk's step can't apply over the unconfirmed one; the refusal asks again, and
    /// the refresh's content puts the text right.
    @Test func aStaleStepResyncs() throws {
      let (document, probe) = try opened()
      #expect(document.edit([EditorChange(from: 8, to: 8, text: "More.\n")]))
      try take(
        document,
        #"{"type":"editor-changes","rev":2,"base_rev":1,"changes":[{"from":8,"to":8,"text":"Agent line.\n"}],"origin":"disk"}"#
      )
      #expect(document.resyncing)
      #expect(!document.canEdit, "no typing on a text out of step")
      #expect(probe.applied.isEmpty)
      try take(
        document, #"{"type":"editor-edit-refused","reason":"stale","base_rev":1,"rev":2,"tag":"t-1"}"#)
      guard case .refresh = probe.sent.last else {
        Issue.record("no refresh sent")
        return
      }
      try take(document, #"{"type":"editor-state","state":"ok","rev":2,"saved_rev":2}"#)
      try take(
        document,
        ##"{"type":"editor-content","rev":2,"path":"docs/notes.md","media_type":"text/markdown","length":20,"size":20,"sha256":"cc","modified":"m","chunk":0,"chunks":1,"data":"# Notes\nAgent line.\n"}"##
      )
      #expect(document.text == "# Notes\nAgent line.\n")
      #expect(!document.resyncing)
      #expect(document.canEdit)
      #expect(document.generation == 2, "a whole new text: the view's history starts afresh")
    }

    @Test func aReaderSeesTheWritersStepsAndCantType() throws {
      let (document, probe) = document()
      try take(document, Self.opening[0])
      try take(document, #"{"type":"editor-role","role":"reader"}"#)
      try take(document, Self.opening[2])
      #expect(!document.canEdit)
      #expect(!document.edit([EditorChange(from: 0, to: 0, text: "x")]))
      #expect(probe.sent.isEmpty)
      try take(
        document,
        ##"{"type":"editor-changes","rev":2,"base_rev":1,"changes":[{"from":0,"to":7,"text":"# My notes"}],"origin":"writer"}"##
      )
      #expect(document.text == "# My notes\n")
      #expect(probe.applied.count == 1)
      document.takeOver()
      guard case .takeOver = probe.sent.last else {
        Issue.record("no take-over sent")
        return
      }
      try take(document, #"{"type":"editor-role","role":"writer"}"#)
      #expect(document.canEdit)
    }

    @Test func losingTheWriterRoleWithUnconfirmedStepsResyncs() throws {
      let (document, probe) = try opened()
      #expect(document.edit([EditorChange(from: 8, to: 8, text: "Mine.\n")]))
      #expect(document.unconfirmed == [1])
      try take(document, #"{"type":"editor-role","role":"reader"}"#)
      #expect(document.unconfirmed.isEmpty, "the steps go, with the text they made")
      #expect(document.resyncing)
      #expect(!document.canEdit)
      guard case .refresh = probe.sent.last else {
        Issue.record("no refresh sent")
        return
      }
      try take(document, #"{"type":"editor-state","state":"ok","rev":1,"saved_rev":1}"#)
      try take(document, Self.opening[2])
      #expect(document.text == "# Notes\n", "the process's text, not the unconfirmed one")
      #expect(!document.resyncing)
      #expect(document.role == .reader)
    }

    @Test func losingTheWriterRoleWithNothingUnconfirmedDoesNotResync() throws {
      let (document, probe) = try opened()
      let before = probe.sent.count
      try take(document, #"{"type":"editor-role","role":"reader"}"#)
      #expect(!document.resyncing)
      #expect(probe.sent.count == before)
    }

    @Test func losingTheWriterRoleWithUnconfirmedStepsFlagsTheLostEdits() throws {
      let (document, _) = try opened()
      #expect(!document.lostEdits)
      #expect(document.edit([EditorChange(from: 8, to: 8, text: "Mine.\n")]))
      #expect(!document.lostEdits, "typing alone loses nothing")
      try take(document, #"{"type":"editor-role","role":"reader"}"#)
      #expect(!document.lostEdits, "the content settles it")
      try take(document, #"{"type":"editor-state","state":"ok","rev":1,"saved_rev":1}"#)
      try take(document, Self.opening[2])
      #expect(document.lostEdits, "the process's text lacks the step")
      document.acknowledgeLostEdits()
      #expect(!document.lostEdits)
    }

    @Test func losingTheWriterRoleWithNothingUnconfirmedLosesNothing() throws {
      let (document, _) = try opened()
      try take(document, #"{"type":"editor-role","role":"reader"}"#)
      #expect(!document.lostEdits)
    }

    @Test func aRefusedStepFlagsTheLostEdits() throws {
      let (document, _) = try opened()
      #expect(document.edit([EditorChange(from: 8, to: 8, text: "Mine.\n")]))
      try take(
        document,
        #"{"type":"editor-edit-refused","reason":"stale","base_rev":1,"rev":2,"tag":"t-1"}"#)
      #expect(!document.lostEdits, "the content settles it")
      try take(document, #"{"type":"editor-state","state":"ok","rev":2,"saved_rev":2}"#)
      try take(document, Self.opening[2])
      #expect(document.lostEdits)
    }

    @Test func aResyncWithNothingUnconfirmedLosesNothing() throws {
      let (document, _) = try opened()
      try take(
        document,
        #"{"type":"editor-edit-refused","reason":"stale","base_rev":1,"rev":2,"tag":"t-1"}"#)
      #expect(document.resyncing)
      #expect(!document.lostEdits)
    }

    // MARK: Resuming

    /// The edits sent so far: base revision, changes and tag.
    private struct SentEdit {
      let base: Int
      let changes: [EditorChange]
      let tag: String?
    }

    private func edits(_ probe: Probe) -> [SentEdit] {
      var found: [SentEdit] = []
      for frame in probe.sent {
        if case .edit(let base, let changes, _, let tag) = frame {
          found.append(SentEdit(base: base, changes: changes, tag: tag))
        }
      }
      return found
    }

    @Test func resumingSendsTheUnconfirmedStepsAgainInOrder() throws {
      let (document, probe) = try opened()
      let first = [EditorChange(from: 8, to: 8, text: "One.\n")]
      let second = [EditorChange(from: 13, to: 13, text: "Two.\n")]
      #expect(document.edit(first))
      #expect(document.edit(second))
      probe.sent.removeAll()
      document.resume()
      let again = edits(probe)
      #expect(again.map { $0.base } == [1, 2])
      #expect(again.map { $0.changes } == [first, second])
      #expect(Set(again.compactMap { $0.tag }).count == 2, "each with a tag of its own")
      #expect(document.unconfirmed == [1, 2], "still waiting for their confirmations")
      #expect(!document.lostEdits)
    }

    @Test func aResentStepTheProcessAcceptsIsConfirmedAsUsual() throws {
      let (document, probe) = try opened()
      #expect(document.edit([EditorChange(from: 8, to: 8, text: "One.\n")]))
      document.resume()
      try take(
        document,
        #"{"type":"editor-changes","rev":2,"base_rev":1,"changes":[{"from":8,"to":8,"text":"One.\n"}],"origin":"writer"}"#
      )
      #expect(document.unconfirmed.isEmpty)
      #expect(document.rev == 2)
      #expect(document.text == "# Notes\nOne.\n", "the text kept what was typed")
      #expect(!document.lostEdits)
      #expect(!document.resyncing)
      #expect(probe.replaced.count == 1, "no reload")
    }

    @Test func aResentStepTheProcessRefusesResyncsAndFlagsTheLostEdits() throws {
      let (document, probe) = try opened()
      #expect(document.edit([EditorChange(from: 8, to: 8, text: "One.\n")]))
      #expect(document.edit([EditorChange(from: 13, to: 13, text: "Two.\n")]))
      document.resume()
      probe.sent.removeAll()
      try take(
        document,
        #"{"type":"editor-edit-refused","reason":"stale","base_rev":1,"rev":3}"#)
      #expect(!document.lostEdits, "the content settles it")
      #expect(document.resyncing)
      #expect(document.unconfirmed.isEmpty)
      #expect(!document.canEdit)
      #expect(probe.sent.count == 1)
      guard case .refresh = probe.sent.last else {
        Issue.record("no refresh sent")
        return
      }
      // The second step's refusal comes too: the refresh already asked.
      try take(
        document,
        #"{"type":"editor-edit-refused","reason":"stale","base_rev":2,"rev":3}"#)
      #expect(probe.sent.count == 1, "no second refresh")
      try take(document, #"{"type":"editor-state","state":"ok","rev":3,"saved_rev":3}"#)
      try take(
        document,
        ##"{"type":"editor-content","rev":3,"path":"docs/notes.md","media_type":"text/markdown","length":15,"size":15,"sha256":"cc","modified":"m","chunk":0,"chunks":1,"data":"# Notes\nAgent.\n"}"##
      )
      #expect(document.text == "# Notes\nAgent.\n", "the process's text")
      #expect(!document.resyncing)
      #expect(document.lostEdits)
    }

    @Test func aStepTheProcessAlreadyAppliedRaisesNothingWhenItsContentComes() throws {
      let (document, probe) = try opened()
      #expect(document.edit([EditorChange(from: 8, to: 8, text: "One.\n")]))
      document.resume()
      // The process had the step before the connection dropped: the resend is stale.
      try take(
        document,
        #"{"type":"editor-edit-refused","reason":"stale","base_rev":1,"rev":2}"#)
      #expect(document.resyncing)
      #expect(document.unconfirmed.isEmpty)
      try take(document, #"{"type":"editor-state","state":"ok","rev":2,"saved_rev":2}"#)
      try take(
        document,
        ##"{"type":"editor-content","rev":2,"path":"docs/notes.md","media_type":"text/markdown","length":13,"size":13,"sha256":"cc","modified":"m","chunk":0,"chunks":1,"data":"# Notes\nOne.\n"}"##
      )
      #expect(document.text == "# Notes\nOne.\n")
      #expect(!document.lostEdits, "the content equals the local text")
      #expect(!document.resyncing)
      #expect(document.canEdit)
      #expect(probe.replaced.count == 2)
    }

    @Test func resumingWithNothingWaitingSendsNothing() throws {
      let (document, probe) = try opened()
      let before = probe.sent.count
      document.resume()
      #expect(probe.sent.count == before)
    }

    @Test func aReaderResumingSendsNothing() throws {
      let (document, probe) = try opened()
      #expect(document.edit([EditorChange(from: 8, to: 8, text: "One.\n")]))
      try take(document, #"{"type":"editor-role","role":"reader"}"#)
      probe.sent.removeAll()
      document.resume()
      #expect(edits(probe).isEmpty)
    }

    @Test func resumingWhileOutOfStepAsksAgain() throws {
      let (document, probe) = try opened()
      #expect(document.edit([EditorChange(from: 8, to: 8, text: "One.\n")]))
      try take(document, #"{"type":"editor-role","role":"reader"}"#)
      #expect(document.resyncing)
      probe.sent.removeAll()
      document.resume()
      #expect(probe.sent.count == 1)
      guard case .refresh = probe.sent.last else {
        Issue.record("no refresh sent")
        return
      }
    }

    @Test func aMergeIsResolvedWithTheChoices() throws {
      let (document, probe) = try opened()
      try take(document, #"{"type":"editor-state","state":"ok","rev":4,"saved_rev":4}"#)
      try take(
        document,
        ##"{"type":"editor-content","rev":4,"path":"docs/notes.md","media_type":"text/markdown","length":36,"size":36,"sha256":"dd","modified":"m","chunk":0,"chunks":1,"data":"# My notes\nHello, world\nAgent line.\n"}"##
      )
      try take(
        document,
        #"{"type":"editor-state","state":"merging","detail":{"message":"Changed on disk while your edits waited"},"rev":4,"saved_rev":3}"#
      )
      try take(
        document,
        ##"{"type":"editor-merge","yours_rev":4,"sha256":"85f8","modified":"2026-11-12T23:41:00+11:00","length":41,"differences":[{"yours":{"from":0,"to":11},"disk":{"from":0,"to":8}},{"yours":{"from":24,"to":36},"disk":{"from":21,"to":41}}],"chunk":0,"chunks":1,"data":"# Notes\nHello, world\nAgent line, edited.\n"}"##
      )
      #expect(document.merge?.differences.count == 2)
      #expect(!document.canEdit, "the process takes no edits while it merges")
      #expect(document.resolve([1: .disk]))
      guard case .resolve(let sha, _, _, let data, _) = probe.sent.last else {
        Issue.record("no resolve sent")
        return
      }
      #expect(sha == "85f8")
      #expect(data == "# My notes\nHello, world\nAgent line, edited.\n")
      try take(document, #"{"type":"editor-state","state":"ok","rev":5,"saved_rev":5}"#)
      #expect(document.merge == nil)
    }

    @Test func aStateWithNoTextClearsIt() throws {
      let (document, probe) = try opened()
      try take(
        document,
        #"{"type":"editor-state","state":"refused","detail":{"message":"no","rule":"deny files-read ~/.ssh/"},"rev":0,"saved_rev":0}"#
      )
      #expect(!document.hasText)
      #expect(document.text.isEmpty)
      #expect(probe.replaced.last == "")
      #expect(document.detail.rule == "deny files-read ~/.ssh/")
    }

    @Test func aFailedSaveKeepsTheTextAndTheMark() throws {
      let (document, _) = try opened()
      try take(
        document,
        #"{"type":"editor-state","state":"save-failed","detail":{"message":"No space left on device"},"rev":1,"saved_rev":1}"#
      )
      #expect(document.isUnsaved)
      #expect(document.canEdit, "edits go on; the next save retries")
      #expect(document.text == "# Notes\n")
    }

    // MARK: File sessions (v1.104.0)

    @Test func theConversationsChangesGoToTheirOwnHook() throws {
      let (document, probe) = try opened()
      var conversation: [[EditorChange]] = []
      document.onConversationChanges = { conversation.append($0) }
      try take(
        document,
        #"{"type":"editor-changes","rev":2,"base_rev":1,"changes":[{"from":2,"to":7,"text":"Plans"}],"origin":"conversation"}"#
      )
      #expect(document.text == "# Plans\n")
      #expect(conversation == [[EditorChange(from: 2, to: 7, text: "Plans")]])
      #expect(probe.applied.isEmpty, "one undo group, not a change from elsewhere")
      // Without the hook, as any change from elsewhere.
      document.onConversationChanges = nil
      try take(
        document,
        #"{"type":"editor-changes","rev":3,"base_rev":2,"changes":[{"from":0,"to":0,"text":"x"}],"origin":"conversation"}"#
      )
      #expect(probe.applied == [[EditorChange(from: 0, to: 0, text: "x")]])
    }

    @Test func theConversationsSelectionIsShownOnlyWhenCurrent() throws {
      let (document, _) = try opened()
      var shown: [EditorSpan] = []
      document.onConversationSelection = { shown.append($0) }
      try take(
        document,
        #"{"type":"editor-selection","rev":1,"selection":{"from":2,"to":7},"origin":"conversation"}"#)
      try take(
        document,
        #"{"type":"editor-selection","rev":1,"selection":{"from":0,"to":1},"origin":"writer"}"#)
      try take(
        document,
        #"{"type":"editor-selection","rev":9,"selection":{"from":0,"to":1},"origin":"conversation"}"#)
      #expect(shown == [EditorSpan(from: 2, to: 7)], "the writer's own and a stale one aren't")
    }

    @Test func theWritersSelectionGoesUpOnceEach() throws {
      let (document, probe) = try opened()
      #expect(document.select(EditorSpan(from: 2, to: 7)))
      #expect(!document.select(EditorSpan(from: 2, to: 7)), "unchanged: not again")
      #expect(!document.select(EditorSpan(from: 0, to: 99)), "past the text")
      guard case .select(let rev, let span, _, let tag) = probe.sent.last else {
        Issue.record("no select sent")
        return
      }
      #expect(rev == 1)
      #expect(span == EditorSpan(from: 2, to: 7))
      #expect(tag?.hasPrefix("t-") == true)
      try take(document, #"{"type":"editor-role","role":"reader"}"#)
      #expect(!document.select(EditorSpan(from: 0, to: 1)), "a reader's isn't the process's")
    }

    @Test func aRetargetKeepsTheText() throws {
      let (document, probe) = try opened()
      #expect(document.edit([EditorChange(from: 8, to: 8, text: "x")]))
      var moved: [String] = []
      document.onRetargeted = { moved.append($0) }
      try take(
        document,
        #"{"type":"editor-retargeted","from":"docs/notes.md","path":"docs/plans.md","rev":1,"tag":"h/m1"}"#
      )
      #expect(moved == ["docs/plans.md"])
      #expect(document.path == "docs/plans.md")
      #expect(document.name == "plans.md")
      #expect(document.text == "# Notes\nx", "the buffer, unconfirmed step and all")
      #expect(document.unconfirmed == [1])
      #expect(probe.replaced.count == 1, "no reload")
    }
  }
#endif
