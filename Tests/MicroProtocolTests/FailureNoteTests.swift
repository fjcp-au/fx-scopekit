import Testing

@testable import MicroProtocol

/// A failed runner's note says `failed (exit N)` (UX wave 4, the line `run-shell: … failed (exit 1)`):
/// the result's `exit code:` line comes second, after `cwd:`, so its first line says nothing.
struct FailureNoteTests {
  @Test func aRunnersFailureNamesItsExitCode() {
    let text = "cwd: /Users/me/src/demo\nexit code: 101\n--- stderr ---\nerror[E0425]\n"
    #expect(MicaReplay.failureNote(text) == "failed (exit 101)")
    #expect(MicaReplay.resultNote(tool: "run-shell", ok: false, text: text) == "failed (exit 101)")
    #expect(MicaReplay.exitCode(in: text) == 101)
  }

  @Test func theLiveSummaryHasNoColonAndSaysTheSame() {
    #expect(MicaReplay.failureNote("exit code 2") == "failed (exit 2)")
    #expect(MicaReplay.resultNote(tool: "run-shell", ok: false, text: "exit code 130") == "failed (exit 130)")
    #expect(MicaReplay.exitCode(in: "\nexit code 2\nmore") == 2)
    #expect(MicaReplay.exitCode(in: "exit code") == nil)
    #expect(MicaReplay.exitCode(in: "exit code 0") == 0)
  }

  @Test func anyOtherFailureKeepsItsFirstLine() {
    #expect(MicaReplay.failureNote("no match found\nmore") == "failed: no match found")
    #expect(MicaReplay.failureNote("") == "failed")
    // exit 0 and a result with the line only after its output name nothing
    #expect(MicaReplay.failureNote("cwd: /x\nexit code: 0\n--- stdout ---\n") == "failed: cwd: /x")
    #expect(MicaReplay.exitCode(in: "--- stdout ---\nexit code: 3\n") == nil)
    #expect(MicaReplay.exitCode(in: "exit code: x") == nil)
  }
}
