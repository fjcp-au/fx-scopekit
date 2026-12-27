import MacsSharedCore
import Testing

/// The working directory's form and label, shared by the Mac (through MicroProtocol's
/// `Workdir`) and the phone (through MacsRemoteAPI's `shownWorkdir`).
struct WorkdirFormTests {
  @Test func pathsComeIntoTheForm() {
    #expect(WorkdirForm.normalise("") == ".")
    #expect(WorkdirForm.normalise("./docs//fixtures/") == "docs/fixtures")
    #expect(WorkdirForm.normalise("a/../b") == "b")
    #expect(WorkdirForm.normalise("..") == nil, "above the root")
    #expect(WorkdirForm.normalise("/abs") == nil, "absolute")
  }

  @Test func theLabel() {
    #expect(WorkdirForm.shown("../x") == "$/", "not in the form: the root")
    #expect(WorkdirForm.shown(".") == "$/")
    #expect(WorkdirForm.shown("docs/fixtures") == "$/docs/fixtures/")
  }
}
