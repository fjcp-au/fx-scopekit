import Foundation
import MacsSharedCore
import Testing

/// The agent and worker states design (2026-12-01): tokens, tables and the fallbacks.
struct AgentWorkerStatusTests {
  @Test func anAgentTokenDecodesAndAnUnknownOneIsUnknown() {
    #expect(AgentStatus(token: "waiting-on-ai") == .waitingOnAI)
    #expect(AgentStatus(token: "stopped-has-mail") == .stoppedHasMail)
    #expect(AgentStatus(token: "from-the-future") == .unknown)
    #expect(AgentStatus.from(["status": "idle"]) == .idle)
    #expect(AgentStatus.from(["status": "zzz"]) == .unknown)
    #expect(AgentStatus.from([:]) == nil)
    #expect(AgentStatus.from(["status": 3]) == nil)
  }

  @Test func everyAgentTokenRoundTrips() {
    for status in AgentStatus.allCases where status != .unknown {
      #expect(AgentStatus(token: status.token) == status)
    }
  }

  @Test func outputChangesTheNameOfTheWaitingStates() {
    #expect(AgentStatus.waitingOnAI.displayName(spinning: true) == "AI output")
    #expect(AgentStatus.waitingOnAI.displayName(spinning: false) == "Waiting on AI")
    #expect(AgentStatus.waitingOnWorker.displayName(spinning: true) == "Tool running")
    #expect(AgentStatus.waitingOnWorker.displayName(spinning: false) == "Tool running")
    #expect(AgentStatus.compacting.displayName(spinning: true) == "Compacting")
    #expect(AgentStatus(token: "compacting") == .compacting)
  }

  @Test func theAgentFallbackFollowsTheRules() {
    #expect(AgentStatus(harnessState: "approval") == .needsApproval)
    #expect(AgentStatus(harnessState: "waiting") == .hasQuestion)
    #expect(AgentStatus(harnessState: "working") == .waitingOnAI)
    #expect(AgentStatus(harnessState: "working", tool: true) == .waitingOnWorker)
    #expect(
      AgentStatus(harnessState: "working", stop: AgentStop(state: .pending)) == .stopsAfterTurn)
    #expect(AgentStatus(harnessState: "idle") == .idle)
    #expect(AgentStatus(harnessState: "idle", held: .pace) == .pausedByPacer)
    #expect(AgentStatus(harnessState: "limited", held: .pace, limit: LimitStatus(kind: .window)) == .pausedByPacer)
    #expect(AgentStatus(harnessState: "limited", limit: LimitStatus(kind: .window)) == .pausedTillReset)
    #expect(
      AgentStatus(harnessState: "limited", held: .pace, stop: AgentStop(state: .stopped, by: "felix")) == .stopped)
    #expect(AgentStatus(harnessState: "paused") == .asleep)
    #expect(AgentStatus(harnessState: nil) == .starting)
    #expect(AgentStatus(harnessState: "idle", ending: .restarting) == .restarting)
    #expect(AgentStatus(harnessState: "working", ending: .stopping) == .exiting)
    #expect(AgentStatus(harnessState: "idle", stop: AgentStop(state: .stopped, by: "felix")) == .stopped)
    #expect(
      AgentStatus(harnessState: "idle", stop: AgentStop(state: .stopped), mail: 2)
        == .stoppedHasMail)
    #expect(AgentStatus(harnessState: "limited") == .pausedForCredit)
  }

  @Test func anAgentWithNoSessionHasItsOwnStates() {
    #expect(AgentStatus(noSession: .failed) == .failed)
    #expect(AgentStatus(noSession: .elsewhere) == .activeElsewhere)
    #expect(AgentStatus(noSession: .exited) == .exited)
    #expect(AgentStatus(noSession: .inactive) == .inactive)
    #expect(AgentStatus(noSession: .inactive, stop: AgentStop(state: .stopped, by: "felix")) == .stopped)
  }

  @Test func whatNeedsTheHumanIsDarkRed() {
    for status in AgentStatus.allCases where status.waitingOnYou {
      let look = status.look()
      #expect(look.tone == .needsYou || look.badge?.tone == .needsYou, "\(status)")
    }
    #expect(AgentStatus.needsApproval.look().badge?.style == .bare)
    #expect(AgentStatus.pausedTillReset.look().badge?.style == .disc)
    #expect(AgentStatus.pausedByPacer.look().badge?.style == .bare)
  }

  @Test func theFallbackEdgeCases() {
    let window = LimitStatus(kind: .window)
    #expect(AgentStatus(harnessState: "limited", limit: window) == .pausedTillReset)
    #expect(
      AgentStatus(harnessState: "approval", stop: AgentStop(state: .pending)) == .needsApproval)
    #expect(
      AgentStatus(harnessState: "working", stop: AgentStop(state: .stopped)) == .waitingOnAI)
    #expect(AgentStatus(harnessState: "unknown") == .unknown)
    #expect(AgentStatus(harnessState: "idle", activity: "x") == .idle)
    #expect(AgentStatus(harnessState: nil, activity: "x") == .starting)
    #expect(AgentStatus(noSession: .failed, stop: AgentStop(state: .stopped)) == .failed)
    #expect(
      AgentStatus(noSession: .inactive, stop: AgentStop(state: .stopped), mail: 1)
        == .stoppedHasMail)
  }

  private func sparkle(
    _ tone: StatusTone, _ fill: RowIconLook.Fill = .solid, _ badge: RowIconLook.Badge? = nil,
    _ motion: RowIconLook.Motion = .still
  ) -> RowIconLook {
    RowIconLook(shape: .sparkle, tone: tone, fill: fill, badge: badge, motion: motion)
  }

  private func cog(
    _ tone: StatusTone, _ fill: RowIconLook.Fill = .solid, _ badge: RowIconLook.Badge? = nil,
    _ motion: RowIconLook.Motion = .still
  ) -> RowIconLook {
    RowIconLook(shape: .cog, tone: tone, fill: fill, badge: badge, motion: motion)
  }

  /// The preview's table, one row per agent state.
  @Test func theAgentTable() {
    typealias Row = (AgentStatus, RowIconLook, MailWake, StateLevel2, Bool)
    let rows: [Row] = [
      (.exiting, sparkle(.idle, .solid, .disc("xmark", .idle, scale: 1.3), .pulse), .later, .windingDown, false),
      (.restarting, sparkle(.idle, .solid, nil, .pulse), .notApplicable, .waking, false),
      (.starting, sparkle(.idle, .solid, nil, .pulse), .notApplicable, .waking, false),
      (.needsApproval, sparkle(.needsYou, .solid, .bare("hand.raised.fill", .needsYou, scale: 1.25)), .no, .waitingOnYou, true),
      (.hasQuestion, sparkle(.needsYou, .solid, .disc("questionmark", .needsYou, scale: 1.3)), .no, .waitingOnYou, true),
      (.stopsAfterTurn, sparkle(.working, .solid, .disc("pause", .working, scale: 1.3), .pulse), .notApplicable, .working, false),
      (.compacting, sparkle(.working, .solid, nil, .pulse), .notApplicable, .working, false),
      (.waitingOnWorker, sparkle(.working, .solid, nil, .tick), .notApplicable, .working, false),
      (.waitingOnAI, sparkle(.working, .solid, nil, .pulse), .notApplicable, .working, false),
      (.activeElsewhere, sparkle(.ended, .outline, .bare("lock.fill", .ended, scale: 1.3)), .no, .off, false),
      (.failed, sparkle(.needsYou, .outline, .disc("exclamationmark", .needsYou, scale: 1.3)), .yes, .off, true),
      (.stoppedHasMail, sparkle(.idle, .solid, .disc("pause", .idle, scale: 1.3)), .no, .resting, false),
      (.stopped, sparkle(.idle, .solid, .disc("pause", .idle, scale: 1.3)), .no, .resting, false),
      (.pausedTillReset, sparkle(.idle, .solid, .disc("clock", .idle)), .no, .resting, false),
      (.pausedForCredit, sparkle(.needsYou, .solid, .disc("dollarsign", .needsYou, scale: 1.3)), .no, .waitingOnYou, true),
      (.pausedByPacer, sparkle(.idle, .solid, .bare("tortoise.fill", .idle)), .no, .resting, false),
      (.asleep, sparkle(.idle, .solid, .disc("moon.fill", .idle)), .yes, .resting, false),
      (.idle, sparkle(.idle), .yes, .resting, false),
      (.exited, sparkle(.ended, .outline, .disc("xmark", .ended, scale: 1.3)), .yes, .off, false),
      (.inactive, sparkle(.ended, .outline), .yes, .off, false),
      (.unknown, sparkle(.needsYou, .outline), .unknown, .unknown, true),
    ]
    #expect(rows.count == AgentStatus.allCases.count)
    for (status, look, wakes, level2, onYou) in rows {
      #expect(status.look() == look, "\(status) look")
      #expect(status.mailWakes == wakes, "\(status) mail")
      #expect(status.level2() == level2, "\(status) level 2")
      #expect(status.waitingOnYou == onYou, "\(status) waiting on you")
    }
    #expect(AgentStatus.stopped.look(sessionRuns: false).fill == .outline)
    #expect(AgentStatus.stoppedHasMail.look(sessionRuns: false).fill == .outline)
    #expect(AgentStatus.stopsAfterTurn.look(inToolCall: true).motion == .tick)
    #expect(AgentStatus.stopped.level2(sessionRuns: false) == .off)
  }

  /// The preview's table, one row per worker state.
  @Test func theWorkerTable() {
    typealias Row = (WorkerStatus, RowIconLook, WorkerAction?, StateLevel2, Bool)
    let rows: [Row] = [
      (.needsApproval, cog(.needsYou, .solid, .bare("hand.raised.fill", .needsYou, scale: 1.25)), .answer, .waitingOnYou, true),
      (.stopping, cog(.idle, .solid, .disc("stop", .idle, scale: 1.3), .pulse), nil, .windingDown, false),
      (.starting, cog(.idle, .solid, nil, .pulse), .stop, .waking, false),
      (.queued, cog(.idle, .solid, .disc("line.3.horizontal", .idle)), .cancel, .waking, false),
      (.running, cog(.working, .solid, nil, .pulse), .stop, .working, false),
      (.idle, cog(.idle), .close, .resting, false),
      (.sleeping, cog(.idle, .solid, .bare("zzz", .idle)), .stop, .resting, false),
      (.scheduled, cog(.ended, .outline, .disc("clock", .ended)), .cancel, .off, false),
      (.failedHarness, cog(.needsYou, .outline, .disc("exclamationmark", .needsYou, scale: 1.3)), .view, .off, true),
      (.failed, cog(.ended, .outline, .disc("exclamationmark", .ended, scale: 1.3)), .view, .off, false),
      (.stopped, cog(.ended, .outline, .disc("stop", .ended, scale: 1.3)), .view, .off, false),
      (.skipped, cog(.ended, .outline, .disc("forward.fill", .ended)), .view, .off, false),
      (.done, cog(.ended, .outline), .view, .off, false),
      (.unknown, cog(.needsYou, .outline), nil, .unknown, true),
    ]
    #expect(rows.count == WorkerStatus.allCases.count)
    for (status, look, action, level2, onYou) in rows {
      #expect(status.look == look, "\(status) look")
      #expect(status.youCan == action, "\(status) you can")
      #expect(status.level2 == level2, "\(status) level 2")
      #expect(status.waitingOnYou == onYou, "\(status) waiting on you")
    }
  }

  @Test func aWorkerTokenDecodesAndAnUnknownOneIsUnknown() {
    #expect(WorkerStatus(token: "failed-harness") == .failedHarness)
    #expect(WorkerStatus(token: "needs-approval") == .needsApproval)
    #expect(WorkerStatus(token: "nope") == .unknown)
    #expect(WorkerStatus.from(["status": "done"]) == .done)
    #expect(WorkerStatus.from([:]) == nil)
  }

  @Test func theWorkerFallbacks() {
    #expect(WorkerStatus(stateWord: "failed", owned: true) == .failed)
    #expect(WorkerStatus(stateWord: "failed", owned: false) == .failedHarness)
    #expect(WorkerStatus(stateWord: "running", owned: true) == .running)
    #expect(WorkerStatus(stateWord: nil, owned: true) == .unknown)
    #expect(WorkerStatus(shellBusy: true) == .running)
    #expect(WorkerStatus(shellBusy: false) == .idle)
  }

  @Test func theWorkerTableLevels() {
    #expect(WorkerStatus.running.level2 == .working)
    #expect(WorkerStatus.done.level1 == .off)
    #expect(WorkerStatus.running.displayName(spinning: true) == "Running")
    #expect(WorkerStatus.needsApproval.waitingOnYou)
    #expect(WorkerStatus.running.look.shape == .cog)
  }
}
