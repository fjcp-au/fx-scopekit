import Foundation
import MacsSharedCore

// Usage limits and cold-resume gates on MICA's wire (fx-microprotocol 6.6.0,
// `docs/limits.md`): the `limit` event, and the `approve` gate's `choices` and `default`.
// All additive: a line from an older MICA decodes as it did, and a value this build doesn't
// know reads as `other` or is kept as given, never failing the line.

/// The `limit` event's object: why MICA's agent is stopped, and when it lifts. The event is
/// the last value, replayed to a late watcher; the bare event (no `limit`) means not limited.
public struct MicaLimit: Equatable, Hashable, Sendable {
  public var kind: LimitKind
  /// The `usage-limits` source (`claude-subscription`) when there is one.
  public var source: String?
  /// Otherwise the provider's name (`anthropic-opus`).
  public var provider: String?
  /// The window's name as the provider gave it (`five_hour`, `seven_day`): shown as given.
  public var window: String?
  /// When it lifts; nil for credit, and for a cap whose text gave none.
  public var resetsAt: Date?
  /// A top-up lifts it sooner (the wire sends it only when true).
  public var topup: Bool
  /// The provider's own words: shown, never parsed.
  public var message: String?
  /// When the limit was first seen, like `2026-11-26 14:07:54+08:00`.
  public var since: String?
  /// The address MICA mailed about it; nil when it mailed no one, or hasn't yet.
  public var beaconTo: String?
  /// The limit is on the emergency provider (sent only when true); a credit-out there is
  /// `credit` with this set.
  public var emergency: Bool
  /// The Claude account it was hit on (mitp 6.18.0); nil when unknown.
  public var account: String?

  public init(
    kind: LimitKind, source: String? = nil, provider: String? = nil, window: String? = nil,
    resetsAt: Date? = nil, topup: Bool = false, message: String? = nil, since: String? = nil,
    beaconTo: String? = nil, emergency: Bool = false, account: String? = nil
  ) {
    self.account = account
    self.kind = kind
    self.source = source
    self.provider = provider
    self.window = window
    self.resetsAt = resetsAt
    self.topup = topup
    self.message = message
    self.since = since
    self.beaconTo = beaconTo
    self.emergency = emergency
  }

  /// What a row shows of it: `LimitStatus.words(now:timeZone:)` says it.
  public var status: LimitStatus { LimitStatus(kind: kind, resetsAt: resetsAt, topup: topup, emergency: emergency, account: account)
  }

  /// The limit in a decoded JSON object. Always an object when the event carries one: a
  /// missing or unknown `kind` reads as `other`, so the row still says limited.
  init(object: [String: Any]) {
    let f = MicaMessage.Fields(object)
    self.init(
      kind: LimitKind(wire: f.string("kind")), source: f.string("source"),
      provider: f.string("provider"), window: f.string("window"),
      resetsAt: f.double("resets_at").map { Date(timeIntervalSince1970: $0) },
      topup: f.bool("topup") ?? false, message: f.string("message"), since: f.string("since"),
      beaconTo: f.string("beacon_to"), emergency: f.bool("emergency") ?? false,
      account: UntrustedText.display(f.string("account")))
  }
}

/// One choice of an approval: the id is the answer, the label is what a button says. The type
/// lives in MacsSharedCore (`ApprovalChoice`), where the harness wire uses it too.
public typealias MicaChoice = ApprovalChoice

/// The choices an `approve` gate offers instead of yes and no (the cold-resume gate's: Send,
/// Compact first, Clear context, Cancel). The answer is the chosen id, sent as the gate's
/// decision (the same raw answer `y` is: `MicaTranscript.gateAsk` names the gate for a
/// harness's `decide`). A gate with no choices keeps y/N: a transcript's `gateChoices` is
/// nil for it. The type lives in MacsSharedCore (`ApprovalChoices`).
public typealias MicaChoices = ApprovalChoices

extension ApprovalChoices {
  /// The choices in a decoded `approve` line's fields: `choices` and `default`. Nil with
  /// none, so an older MICA's gate stays y/N.
  static func decode(_ f: MicaMessage.Fields) -> ApprovalChoices? {
    decode(choices: f.object["choices"], default: f.string("default"))
  }
}
