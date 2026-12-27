import Foundation

/// One plain `label: detail` line of the transcript (UX wave 4, item `20261123215721`,
/// "simplify the transcript's look"; the user's choices of 2026-11-26: variant A, monospaced lines,
/// the network line as host plus `/…`): what a tool call, a shell command, a network report,
/// a notice or a compaction looks like once everything but the replies, the user's own words
/// and the approval cards is a line. Pure data and text arithmetic, so macs and isos draw the
/// same words and cut them alike; the tones (`TranscriptStyle.lineLabelShare` and
/// `lineDetailShare`), the monospaced font and the clicks are the apps'.
///
/// - **The words:** `label`, then `: `, then `detail`; `reason` follows a blocked line's
///   detail in the detail's tone (`blocked: github.com:443  not in the network rules`), and
///   `failure` ends a failed call's line (`failed (exit 1)`), in red.
/// - **The cuts:** a line is one line. `fit(columns:)` says what shows in a width counted in
///   monospaced characters: the label and the failure always keep their whole width, the
///   reason gives way first, then the detail (a path in the middle, so its file name
///   survives on the phone; any other detail at its tail). Widths count characters, not
///   display columns: wide text (CJK, emoji) overflows, which paths and commands seldom hit.
/// - **Red:** `isProblem` (a `blocked:` line, a problem notice) and `failure`; nothing else.
public struct TranscriptLine: Equatable, Hashable, Sendable {
  /// How the detail is cut when the line is too wide.
  public enum Cut: Equatable, Hashable, Sendable {
    /// At its end, `git log --oneline -5 -- Sou…`.
    case tail
    /// In its middle, so a path's file name survives: `Sources/fx-ma…/MailBadgeModel.swift`.
    case middle
  }

  /// What a click on the line does; the app carries it out.
  public enum Action: Equatable, Hashable, Sendable {
    /// Open the file the detail names (as the call gave it: relative to the microspace, or
    /// spelled `/…`, `~/…` or `$/…`; the apps' link function resolves it, by `FileLinks.resolve`).
    case openFile(path: String)
    /// Go to the folder's shell `shell` (`1`..`4`, `!`), at the command run `run` (`ShellRun.id`).
    case goToShell(shell: String, run: String)
    /// Open the compaction's summary in a viewer.
    case showCompaction(CompactionSummary)
    /// Ask for the earlier entries the replay left out.
    case showEarlier
    /// Open the call's details (its arguments and output): `entry` is its tool row's entry id,
    /// for `MicaTranscript.callDetail(forEntry:)`. Only on a call with no other action.
    case showCallDetails(entry: Int)
  }

  /// `read-file`, `run-shell`, `network`, `blocked`, `note`, `compacted`, `approval`, `shell`,
  /// `stderr`, `context`: without its colon.
  public var label: String
  public var detail: String
  public var cut: Cut
  /// Words after a `blocked:` line's detail, in the detail's tone; nil for any other line.
  public var reason: String?
  /// The line is red: a refusal, or a notice that reads as a problem.
  public var isProblem: Bool
  /// A failed call's ending, red and never cut: `failed (exit 1)`, or `failed: <why>` (the why
  /// cut to `failureLimit`); nil for a call that did not fail.
  public var failure: String?
  public var action: Action?
  /// The call ran outside the sandbox: the app draws a yellow triangle before the label.
  public var unsandboxed: Bool

  public init(
    label: String, detail: String = "", cut: Cut = .tail, reason: String? = nil,
    isProblem: Bool = false, failure: String? = nil, action: Action? = nil,
    unsandboxed: Bool = false
  ) {
    self.unsandboxed = unsandboxed
    self.label = label
    self.detail = detail
    self.cut = cut
    self.reason = reason
    self.isProblem = isProblem
    self.failure = failure.map(Self.limitedFailure)
    self.action = action
  }

  /// The longest a failure's words run, in characters, so one long error never crowds the
  /// command out of the line.
  public static let failureLimit = 40

  private static func limitedFailure(_ text: String) -> String {
    text.count <= failureLimit ? text : String(text.prefix(failureLimit - 1)) + "…"
  }

  /// The line as plain text: what copy and accessibility say.
  public var text: String {
    var parts = [detail.isEmpty ? label + ":" : "\(label): \(detail)"]
    if let reason { parts.append(reason) }
    if let failure { parts.append(failure) }
    return parts.joined(separator: "  ")
  }

  // MARK: Fitting

  /// What shows of a line in `columns` monospaced characters.
  public struct Fitted: Equatable, Sendable {
    /// `read-file:`, with its colon.
    public var label: String
    public var detail: String
    public var reason: String?
    public var failure: String?
  }

  /// The gap between the parts of a line, in characters: after the label's colon, and before a
  /// reason or a failure.
  public static let gap = 1
  private static let wideGap = 2

  /// The line cut to `columns` characters: the label and the failure whole, then the detail
  /// before the reason, the reason taking what the detail leaves. A width too small for the
  /// label and the failure still shows them whole (the line overflows, it never drops them).
  public func fit(columns: Int) -> Fitted {
    let labelText = label + ":"
    let failureWidth = failure.map { $0.count + Self.wideGap } ?? 0
    var room = columns - labelText.count - (detail.isEmpty ? 0 : Self.gap) - failureWidth
    room = max(room, 0)
    var shownDetail = detail
    var shownReason = reason
    if let reasonText = reason {
      let detailWidth = min(detail.count, room)
      let spare = room - detailWidth - Self.wideGap
      shownReason = spare >= 2 ? Self.cutTail(reasonText, to: spare) : nil
    }
    let reasonWidth = shownReason.map { $0.count + Self.wideGap } ?? 0
    let detailRoom = max(room - reasonWidth, 0)
    if detail.count > detailRoom {
      shownDetail = cut == .middle ? Self.cutMiddle(detail, to: detailRoom)
        : Self.cutTail(detail, to: detailRoom)
    }
    return Fitted(label: labelText, detail: shownDetail, reason: shownReason, failure: failure)
  }

  /// `text` cut at its end to `limit` characters, the last one `…`; whole when it fits, empty
  /// when there is no room.
  public static func cutTail(_ text: String, to limit: Int) -> String {
    guard text.count > limit else { return text }
    guard limit > 0 else { return "" }
    return String(text.prefix(limit - 1)) + "…"
  }

  /// A path cut in its middle to `limit` characters: the head, `…`, then `/` and the file name
  /// whole (`Sources/fx-ma…/MailBadgeModel.swift`). A file name too long for the room keeps
  /// its end, with its extension (`…lBadgeModel.swift`); text with no `/` is cut that way too.
  public static func cutMiddle(_ text: String, to limit: Int) -> String {
    guard text.count > limit else { return text }
    guard limit > 0 else { return "" }
    if limit == 1 { return "…" }
    guard let slash = text.lastIndex(of: "/") else { return "…" + String(text.suffix(limit - 1)) }
    let tail = String(text[slash...])  // `/MailBadgeModel.swift`
    let headRoom = limit - tail.count - 1
    guard headRoom >= 1 else { return "…" + String(text.suffix(limit - 1)) }
    return String(text.prefix(headRoom)) + "…" + tail
  }
}
