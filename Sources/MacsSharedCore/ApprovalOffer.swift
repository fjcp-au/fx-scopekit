import Foundation

/// What an approval card offers beside Approve and Deny, from the request's
/// `read_pass_host` (fx-microprotocol's `docs/read-pass-answer.md`; since 6.16.0): the Mac's
/// card and the phone's draw the same buttons from it, so the two cannot drift.
///
/// - **No read pass offered** (`readPassHost` nil): the card has "Approve for 5 Minutes".
/// - **A read pass offered** (a host, or empty when there is none to name, as at
///   `chrome-tabs`): the card has "Approve reads on HOST" ("Approve reads" when empty),
///   which answers `r`, and no "Approve for 5 Minutes", which is not offered there.
public struct ApprovalOffer: Equatable, Sendable {
  /// The answer that takes the read pass.
  public static let readPassAnswer = "r"

  /// The request's `read_pass_host`: nil when `r` is not offered, empty when it is offered
  /// with no host to name. Shown, never parsed.
  public var readPassHost: String?

  /// The request's `five_minutes` (fx-microprotocol 8.19.0, `docs/approve-five-minutes.md`): the
  /// gate says whether a `5` opens the pass. Nil from an older micro harness: the card falls
  /// back to `noPassCommand(_:)`.
  public var fiveMinutes: Bool?

  public init(readPassHost: String? = nil, fiveMinutes: Bool? = nil) {
    self.readPassHost = readPassHost
    self.fiveMinutes = fiveMinutes
  }

  /// Whether `r` is offered at this prompt.
  public var offersReadPass: Bool { readPassHost != nil }

  /// Whether the card shows "Approve for 5 Minutes", judged from the read pass alone: not at
  /// a prompt that offers it, and not where the gate said `five_minutes` false. A client that
  /// knows the command should use `offersFiveMinutes(command:)`, which also applies the
  /// fallback when the gate said nothing.
  public var offersFiveMinutes: Bool { readPassHost == nil && fiveMinutes != false }

  /// Whether the card shows "Approve for 5 Minutes" for the approval of `command`: no read
  /// pass offered, and the gate's own word when it sent `five_minutes`. Without that word (an
  /// older micro harness) the fallback is fx-macroharness's own rule: no pass opens for a
  /// `chrome-*` command, `set-pacing:` or a toolbox's gated line (`tool --- /line`), where a
  /// `5` approves that call alone.
  public func offersFiveMinutes(command: String) -> Bool {
    guard readPassHost == nil else { return false }
    return fiveMinutes ?? !Self.noPassCommand(command)
  }

  /// Whether `command` is a gate that opens no five-minute pass, by fx-macroharness's rule
  /// (`Gate::five_minutes`): the fallback for a request with no `five_minutes`.
  public static func noPassCommand(_ command: String) -> Bool {
    if command.hasPrefix("chrome-") || command.hasPrefix("set-pacing:") { return true }
    guard let range = command.range(of: " --- ") else { return false }
    let tool = command[..<range.lowerBound]
    return !tool.isEmpty && tool.allSatisfy { $0 == "-" || ($0.isASCII && $0.isLowercase) }
  }

  /// The row label of a `5` the harness took as a plain yes.
  public static let noPassLabel = "Approved: this gate has no five-minute pass"

  /// The read-pass button's title: "Approve reads on docs.rs", or "Approve reads" when
  /// there is no host to name; nil when the pass is not offered.
  public var readPassTitle: String? {
    guard let host = readPassHost else { return nil }
    return host.isEmpty ? "Approve reads" : "Approve reads on \(host)"
  }

  /// The read-pass button's help text; nil when the pass is not offered.
  public var readPassHelp: String? {
    guard let host = readPassHost else { return nil }
    let where_ = host.isEmpty ? "" : " on \(host)"
    return "Approve this, and every read-only Chrome call\(where_) until the agent's session ends, a new conversation, a chrome-close, or Chrome quitting"
  }

  /// The row label of an `r` answer: "Approved reads on docs.rs", or "Approved reads" with
  /// no host to name.
  public static func approvedReadsLabel(readPassHost: String?) -> String {
    guard let host = readPassHost, !host.isEmpty else { return "Approved reads" }
    return "Approved reads on \(host)"
  }
}
