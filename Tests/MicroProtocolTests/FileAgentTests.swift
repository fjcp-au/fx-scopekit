#if canImport(Observation)
  import Foundation
  import Testing

  @testable import MicroProtocol

  /// A file session's agent (v1.104.0): asleep, the transcript shows the history read
  /// from the conversation's files, and the first message wakes it; MICA's start replay
  /// then replaces what was read.
  @MainActor
  struct FileAgentTests {
    private static let prompt = MicaOutput.message(
      .prompt(percent: 0, provider: "p", conversation: "c"))

    private func asleepWithHistory() throws -> MicaTranscript {
      let transcript = MicaTranscript()
      transcript.started()
      transcript.asleep()
      let text = try String(
        contentsOf: WireTests.fixture("v2/segment-short.jsonl"), encoding: .utf8)
      for output in SegmentHistory.outputs(segment: text, conversation: "c") {
        transcript.apply(output)
      }
      return transcript
    }

    @Test func asleepShowsTheHistoryAndTakesAMessage() throws {
      let transcript = try asleepWithHistory()
      #expect(transcript.isAsleep)
      #expect(!transcript.entries.isEmpty, "the history, read from the segment")
      #expect(!transcript.isWorking, "no spinner: nothing runs")
      #expect(!transcript.canLoadEarlier)
      #expect(transcript.gate == nil)
      #expect(transcript.submit("   ") == nil, "an empty line wakes nothing")
      #expect(transcript.isAsleep)
    }

    @Test func theFirstMessageWakesItAndTheStartReplayReplacesTheHistory() throws {
      let transcript = try asleepWithHistory()
      let read = transcript.entries.count
      #expect(read > 1)
      let input = transcript.submit("tidy this file", editorContext: nil)
      #expect(input == .line("tidy this file"), "a plain line: the harness wakes MICA with it")
      #expect(!transcript.isAsleep)
      transcript.awake()
      #expect(transcript.isRunning)
      transcript.apply(.message(.historyBegin(conversation: "c", reason: .start)))
      transcript.apply(.message(.historyDone(omitted: 0)))
      #expect(transcript.entries.count < read, "MICA's replay, not the history read asleep")
      transcript.apply(Self.prompt)
      #expect(transcript.gate == .prompt)
    }

    @Test func goingBackToSleepClosesTheGate() {
      let transcript = MicaTranscript()
      transcript.started()
      transcript.apply(Self.prompt)
      #expect(transcript.gate == .prompt)
      transcript.asleep()
      #expect(transcript.isAsleep)
      #expect(transcript.gate == nil)
      #expect(transcript.isRunning, "the session runs on; only its agent sleeps")
      #expect(transcript.submit("again") == .line("again"))
    }

    @Test func aSegmentReadsAsAWholeReplay() throws {
      let text = try String(
        contentsOf: WireTests.fixture("v2/segment-short.jsonl"), encoding: .utf8)
      let entries = SegmentHistory.entries(segment: text)
      #expect(entries.map(\.seq) == Array(1...entries.count), "the header skipped")
      let outputs = SegmentHistory.outputs(segment: text, conversation: "c", keeping: 3)
      #expect(outputs.first == .message(.historyBegin(conversation: "c", reason: .request)))
      #expect(outputs.count == 5)
      #expect(outputs.last == .message(.historyDone(omitted: entries.count - 3)))
      #expect(SegmentHistory.outputs(segment: "{torn", conversation: "c").count == 2)
    }
  }
#endif
