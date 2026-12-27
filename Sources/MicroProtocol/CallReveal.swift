import Foundation

/// The state of one reveal of a tool call in an agent's transcript (fx-agents-arch
/// `2026-11-27-audit-call-link-design.md`): the audit view's "Show the Call" link carries
/// a call id, and the transcript is to scroll to the row showing that call, loading
/// earlier entries when the call is older than what it holds. The app asks `next(in:)`
/// whenever its transcript changes, and does what it says: send the input, scroll to the
/// entry, wait, or give the note up. The five-page limit lives here only.
///
/// ```swift
/// var reveal = CallReveal(callID: id)
/// switch reveal.next(in: transcript) {
/// case .found(let entryID): scroll(to: entryID)
/// case .loadEarlier(let input): send(input)
/// case .wait: break  // ask again when the transcript changes
/// case .unreachable: showNote("That call is earlier than this transcript holds")
/// }
/// ```
public struct CallReveal: Equatable, Sendable {
  /// The most pages of earlier entries one reveal asks for (the item's "up to five").
  public static let maxPages = 5

  /// The call to show.
  public let callID: String
  /// The pages of earlier entries asked for so far.
  public private(set) var pagesRequested = 0

  public init(callID: String) {
    self.callID = callID
  }

  /// What the app does next.
  public enum Step: Equatable, Sendable {
    /// The call's row is the entry `entryID`: scroll to it (about a third from the top),
    /// open it so its output shows (item 114832: for the audit's link and the Tool running
    /// click alike), hold, flash.
    case found(entryID: Int)
    /// Send this input (`MicaTranscript.requestEarlier`'s); ask again when the rows land.
    case loadEarlier(MicaInput)
    /// A load is on its way (the transcript is replaying, or the reader asked for earlier
    /// rows by scrolling up), or a running agent's transcript has not been filled yet: ask
    /// again when it changes.
    case wait
    /// The call can't be reached: nothing earlier can load (an agent that ended, a file
    /// agent asleep, an older MICA whose banners carry no call id, nothing before the
    /// oldest row), or `maxPages` pages were loaded and it still isn't there. The
    /// transcript opens as today, with the note.
    case unreachable
  }

  /// The next step, from what `transcript` holds now. A step to load counts a page. Ask
  /// only once the pane's session has started: an agent that has not yet sent its start is
  /// not running, so an empty transcript reads as `unreachable`.
  @MainActor
  public mutating func next(in transcript: MicaTranscript) -> Step {
    if let entryID = transcript.entryID(forCall: callID) { return .found(entryID: entryID) }
    if transcript.isLoadingEarlier || transcript.isReplaying { return .wait }
    // Nothing held yet: a running agent's replay is still to come; one that isn't running
    // (ended, or not started) has nothing on its way, so waiting would never end.
    if transcript.entries.isEmpty && !transcript.isAsleep {
      return transcript.isRunning ? .wait : .unreachable
    }
    guard pagesRequested < Self.maxPages else { return .unreachable }
    guard let input = transcript.requestEarlier() else { return .unreachable }
    pagesRequested += 1
    return .loadEarlier(input)
  }
}
