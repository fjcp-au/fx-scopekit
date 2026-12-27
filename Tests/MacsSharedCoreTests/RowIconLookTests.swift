import Foundation
import MacsSharedCore
import Testing

/// The looks themselves are tested with their tables (`AgentWorkerStatusTests`); this is what
/// a look can do on its own.
struct RowIconLookTests {
  @Test func anOpenUnsandboxedShellGainsAYellowTriangleWhateverItsTone() {
    let triangle = RowIconLook.Badge.bare("exclamationmark.triangle.fill", .caution, scale: 1.2)
    for status in [WorkerStatus.idle, .running, .starting] {
      let look = status.look.unsandboxed()
      #expect(look.badge == triangle, "\(status)")
      #expect(look.shape == .cog && look.tone == status.look.tone, "\(status)")
      #expect(look.motion == status.look.motion, "\(status)")
    }
  }

  @Test func aStatesOwnBadgeWinsOverTheTriangle() {
    for status in [WorkerStatus.queued, .needsApproval, .stopping, .stopped, .failed] {
      #expect(status.look.unsandboxed() == status.look, "\(status)")
    }
  }

  @Test func anEndedShellHasNoTriangle() {
    for status in [WorkerStatus.done, .unknown] {
      #expect(status.look.fill == .outline)
      #expect(status.look.unsandboxed() == status.look, "\(status)")
    }
  }

  @Test func aStartingWorkerAndAStartingAgentPulse() {
    #expect(WorkerStatus.starting.look.motion == .pulse)
    #expect(AgentStatus.starting.look().motion == .pulse)
  }
}
