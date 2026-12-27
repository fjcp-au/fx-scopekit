import Foundation

// The pacer's wire (fx-microprotocol 6.16.0, `docs/pacing.md`; arch's
// `docs/2026-11-28-pace-to-quota-design.md`, scki-1): the `pacing` event the macro harness sends
// every client, the summary's `held`, and a client's `pacing-set`. Foundation only, so
// MacroHarness decodes and writes it and MicroProtocol's `PacerPane` words it; the Mac and the
// phone draw one thing. Every field is optional on the wire and an older harness sends none of
// it, so a decode that finds nothing reads as "no pacing", never as "stopped".

/// The policy the pacer follows. A name this build doesn't know is `other`, with the name kept.
public enum PacePolicy: Equatable, Hashable, Sendable {
  /// Spend each window's allowance, less a reserve, by its reset.
  case finish
  /// At most one slot, and helpers held.
  case economy
  /// As many slots as the macrospace allows, until a window's budget is gone.
  case maximum
  /// The pacer shows its calculation and holds nothing.
  case off
  case other(String)

  public init(wire: String) {
    switch wire {
    case "finish": self = .finish
    case "economy": self = .economy
    case "maximum": self = .maximum
    case "off": self = .off
    default: self = .other(wire)
    }
  }

  /// The name on the wire.
  public var wire: String {
    switch self {
    case .finish: "finish"
    case .economy: "economy"
    case .maximum: "maximum"
    case .off: "off"
    case .other(let name): name
    }
  }

  /// The policy as a choice a client may ask for; nil for a name this build doesn't know.
  public var choice: PaceChoice? { PaceChoice(rawValue: wire) }
}

/// A policy a client may ask for: the four the wire names, never an `other`.
public enum PaceChoice: String, CaseIterable, Equatable, Hashable, Sendable {
  case finish, economy, maximum, off

  public var policy: PacePolicy { PacePolicy(wire: rawValue) }
}

/// How fast the agents go, as an app words it. Anything else is `other`: a client shows no Pace
/// line for it (a partial or newer state).
public enum PaceSpeed: Equatable, Hashable, Sendable {
  case onCourse, slowing, stopped, maximum, economy
  case other(String)

  public init(wire: String) {
    switch wire {
    case "on-course": self = .onCourse
    case "slowing": self = .slowing
    case "stopped": self = .stopped
    case "maximum": self = .maximum
    case "economy": self = .economy
    default: self = .other(wire)
    }
  }

  public var wire: String {
    switch self {
    case .onCourse: "on-course"
    case .slowing: "slowing"
    case .stopped: "stopped"
    case .maximum: "maximum"
    case .economy: "economy"
    case .other(let name): name
    }
  }

  /// Whether this build knows the word, so the pacer may show it.
  public var isKnown: Bool {
    if case .other = self { false } else { true }
  }
}

/// Why the speed is what it is. Anything else is `other`.
public enum PaceReason: Equatable, Hashable, Sendable {
  /// A window's figures set it, named by `limitingWindow`.
  case window
  /// A window's budget less its reserve is gone: stopped until it resets.
  case reserve
  /// A window is rejected and the credit rule allows nothing more today.
  case credit
  /// The policy decides it.
  case policy
  /// An override decides it.
  case override
  /// No trusted rate yet (a start with no samples, a relaunch, a flat figure).
  case learning
  /// No figures at all (an API provider): the fixed number of slots.
  case api
  case other(String)

  public init(wire: String) {
    switch wire {
    case "window": self = .window
    case "reserve": self = .reserve
    case "credit": self = .credit
    case "policy": self = .policy
    case "override": self = .override
    case "learning": self = .learning
    case "api": self = .api
    default: self = .other(wire)
    }
  }

  public var wire: String {
    switch self {
    case .window: "window"
    case .reserve: "reserve"
    case .credit: "credit"
    case .policy: "policy"
    case .override: "override"
    case .learning: "learning"
    case .api: "api"
    case .other(let name): name
    }
  }
}

/// The summary's `held` on an `idle` agent whose next harness-started line waits for a slot. It
/// is a field, not a state word: an older app maps an unknown state to `unknown`, which it shows
/// as ended. A name this build doesn't know is `other`.
public enum PaceHold: Equatable, Hashable, Sendable {
  case pace
  case other(String)

  public init(wire: String) {
    self = wire == "pace" ? .pace : .other(wire)
  }

  public var wire: String {
    switch self {
    case .pace: "pace"
    case .other(let name): name
    }
  }

  /// The held row's words, in the neutral tone: the agent needs nothing from the user.
  public var words: String {
    switch self {
    case .pace: "Waiting for a slot"
    case .other: "Held"
    }
  }
}

/// An override: a policy for a while, with its end.
public struct PaceOverride: Equatable, Hashable, Sendable {
  public var policy: PacePolicy
  /// When it ends; the pacer falls back to the policy then. Nil when the wire gave no end.
  public var until: Date?
  /// Who set it: `"felix"`, or an agent's address.
  public var by: String?

  public init(policy: PacePolicy, until: Date? = nil, by: String? = nil) {
    self.policy = policy
    self.until = until
    self.by = by
  }
}

/// One window's target, as the pacer works it out.
public struct PaceWindow: Equatable, Hashable, Sendable {
  /// The window, as `usage-limits` names it (`five_hour`, `seven_day`).
  public var name: String
  /// The share to end the window at, 0 to 1 (`1 - reserve`): an app draws a line from now to it
  /// at the reset.
  public var target: Double?
  /// The share it is expected to reach at its reset at the present rate; nil while the rate is
  /// not trusted.
  public var projected: Double?
  public var resetsAt: Date?
  /// The slots this window alone allows; the least over the windows is `Pacing.slots`.
  public var slots: Int?
  /// Why this window gives the slots it does (mitp 6.21.0): `window`, `reserve`, `credit` or
  /// `learning`; nil when the wire has none, or a word outside those four.
  public var reason: PaceReason?

  public init(
    name: String, target: Double? = nil, projected: Double? = nil, resetsAt: Date? = nil,
    slots: Int? = nil, reason: PaceReason? = nil
  ) {
    self.name = name
    self.target = target
    self.projected = projected
    self.resetsAt = resetsAt
    self.slots = slots
    self.reason = reason
  }
}

/// The pacer's latest account switch (`account_switch`, mitp 7.17.0, `docs/pacing.md`): it stays
/// on every `pacing` event until the next one. Both names are untrusted (control characters
/// dropped, cut to 32) and are as in `[pacing] accounts`: `default` is the base account.
public struct PaceAccountSwitch: Equatable, Hashable, Sendable {
  /// Why the pacer did it. A word this build doesn't know is `unknown`, never an error.
  public enum Why: Equatable, Hashable, Sendable {
    /// `from` was spent, so the pacer moved to `to`.
    case spent
    /// An earlier account in the list is free again: the pacer moved back to `to`.
    case lifted
    /// The run that would switch failed: `from` is still active, and `to` is the one tried.
    case failed
    /// Every listed account is spent: nothing moved, `to` is nil, and every agent is held.
    case allSpent
    /// The user's own switch: the pacer keeps `to` until it is spent.
    case pinned
    case unknown

    public init(wire: String?) {
      switch wire {
      case "spent": self = .spent
      case "lifted": self = .lifted
      case "failed": self = .failed
      case "all-spent": self = .allSpent
      case "pinned": self = .pinned
      default: self = .unknown
      }
    }
  }

  /// The active account before; nil when the wire has none.
  public var from: String?
  /// The account moved to or tried; nil when the wire has none (an empty one for `all-spent`).
  public var to: String?
  public var why: Why

  public init(from: String? = nil, to: String? = nil, why: Why = .unknown) {
    self.from = from
    self.to = to
    self.why = why
  }
}

/// The `pacing` event: the pacer's whole state, a last value like `usage-spend`, replayed to a
/// client that attaches later. MICA never sends it. Every field is optional on the wire.
public struct Pacing: Equatable, Sendable {
  /// The policy chosen.
  public var policy: PacePolicy?
  /// The override standing, when there is one.
  public var override: PaceOverride?
  /// How fast the agents go. Nil, or an unknown word: no pacer state (`showsLine`).
  public var speed: PaceSpeed?
  /// The turns that may run at once now; 0 stops new ones. Reads as 0 when the wire has none,
  /// so never show "Stopped" from this alone: read `speed`.
  public var slots: Int
  /// The agents in a turn now.
  public var inUse: Int?
  public var reason: PaceReason?
  /// The window that sets the slots, when one does.
  public var limitingWindow: String?
  /// Each window's target, in the order of the usage figures; empty when there are no figures.
  public var windows: [PaceWindow]
  /// When the pacer worked it out.
  public var observedAt: Date?
  /// The config's limits on slots (mitp 6.21.0): the most at once, and the fixed number for an
  /// API provider.
  public var maxSlots: Int?
  public var apiSlots: Int?
  /// The agents waiting for a slot: held, or granted and not yet in a turn, so it can exceed the
  /// number of agents whose summary says `held: "pace"`.
  public var wanting: Int?
  /// The share kept back, 0 to 1.
  public var reserve: Double?
  /// The credit rule's allowance per day, and the extra-usage spend since the local day began:
  /// both in major units of the `usage-spend` currency.
  public var creditPerDay: Double?
  public var spentToday: Double?
  /// The latest account switch, when the pacer has made or tried one (nil before, with switching
  /// off, and from an older harness).
  public var accountSwitch: PaceAccountSwitch?

  public init(
    policy: PacePolicy? = nil, override: PaceOverride? = nil, speed: PaceSpeed? = nil,
    slots: Int = 0, inUse: Int? = nil, reason: PaceReason? = nil, limitingWindow: String? = nil,
    windows: [PaceWindow] = [], observedAt: Date? = nil, maxSlots: Int? = nil,
    apiSlots: Int? = nil, wanting: Int? = nil, reserve: Double? = nil,
    creditPerDay: Double? = nil, spentToday: Double? = nil,
    accountSwitch: PaceAccountSwitch? = nil
  ) {
    self.accountSwitch = accountSwitch
    self.policy = policy
    self.override = override
    self.speed = speed
    self.slots = slots
    self.inUse = inUse
    self.reason = reason
    self.limitingWindow = limitingWindow
    self.windows = windows
    self.observedAt = observedAt
    self.maxSlots = maxSlots
    self.apiSlots = apiSlots
    self.wanting = wanting
    self.reserve = reserve
    self.creditPerDay = creditPerDay
    self.spentToday = spentToday
  }

  /// A client shows the pacer state only for a speed this build knows: an absent or `other` speed is
  /// a partial or newer state, and the 0 `slots` it reads as is not "Stopped".
  public var showsLine: Bool { speed?.isKnown ?? false }

  /// The window `name`'s target, for the dotted line on its chart.
  public func window(named name: String) -> PaceWindow? { windows.first { $0.name == name } }

  /// The window that sets the slots (`limitingWindow`), when it is among `windows`.
  public var limiting: PaceWindow? { limitingWindow.flatMap(window(named:)) }

  /// The event's fields in a decoded JSON object (the `type` is not read). A field of the wrong
  /// type is absent; a window without a name is skipped, and the others kept.
  public init(object: [String: Any]) {
    func string(_ value: Any?) -> String? { (value as? String).flatMap { $0.isEmpty ? nil : $0 } }
    func date(_ value: Any?) -> Date? {
      UsageSpendJSON.integer(value).map { Date(timeIntervalSince1970: TimeInterval($0)) }
    }
    let override = (object["override"] as? [String: Any]).flatMap { o -> PaceOverride? in
      guard let policy = string(o["policy"]) else { return nil }
      return PaceOverride(policy: PacePolicy(wire: policy), until: date(o["until"]), by: UntrustedText.display(string(o["by"])))
    }
    let windows = (object["windows"] as? [Any] ?? []).compactMap { item -> PaceWindow? in
      guard let w = item as? [String: Any], let name = string(w["name"]) else { return nil }
      return PaceWindow(
        name: name, target: UsageSpendJSON.double(w["target"]),
        projected: UsageSpendJSON.double(w["projected"]), resetsAt: date(w["resets_at"]),
        slots: UsageSpendJSON.integer(w["slots"]).map { max(0, $0) },
        reason: string(w["reason"]).map(PaceReason.init(wire:)).flatMap { (reason: PaceReason) -> PaceReason? in
          switch reason {
          case .window, .reserve, .credit, .learning: return reason
          default: return nil
          }
        })
    }
    func count(_ value: Any?) -> Int? { UsageSpendJSON.integer(value).map { max(0, $0) } }
    func amount(_ value: Any?) -> Double? {
      UsageSpendJSON.double(value).flatMap { $0 >= 0 && $0.isFinite ? $0 : nil }
    }
    let accountSwitch = (object["account_switch"] as? [String: Any]).map { s in
      PaceAccountSwitch(
        from: UntrustedText.display(string(s["from"])),
        to: UntrustedText.display(string(s["to"])), why: .init(wire: string(s["why"])))
    }
    self.init(
      policy: string(object["policy"]).map(PacePolicy.init(wire:)), override: override,
      speed: string(object["speed"]).map(PaceSpeed.init(wire:)),
      slots: max(0, UsageSpendJSON.integer(object["slots"]) ?? 0),
      inUse: UsageSpendJSON.integer(object["in_use"]).map { max(0, $0) },
      reason: string(object["reason"]).map(PaceReason.init(wire:)),
      limitingWindow: string(object["limiting_window"]), windows: windows,
      observedAt: date(object["observed_at"]), maxSlots: count(object["max_slots"]),
      apiSlots: count(object["api_slots"]), wanting: count(object["wanting"]),
      reserve: amount(object["reserve"]).flatMap { $0 <= 1 ? $0 : nil },
      creditPerDay: amount(object["credit_per_day"]), spentToday: amount(object["spent_today"]),
      accountSwitch: accountSwitch)
  }
}

/// How long an override lasts: the `for` of `pacing-set`.
public enum PaceLength: String, CaseIterable, Equatable, Hashable, Sendable {
  case thirtyMinutes = "30m"
  case oneHour = "1h"
  /// Until the next reset of the 5-hour window: the default.
  case untilReset = "reset"
}

/// A client's `pacing-set`: exactly one of three forms, so an invalid request can't be built (the
/// macro harness drops one, and gives no answer; the new state follows as `pacing`).
public enum PacingChange: Equatable, Hashable, Sendable {
  /// Choose the policy; it stays.
  case policy(PaceChoice)
  /// A policy for a while.
  case override(PaceChoice, for: PaceLength = .untilReset)
  /// End the override now: back to the policy.
  case back

  /// The request's fields, less its `type` and `req`: `{"policy":"finish"}`,
  /// `{"override":"maximum","for":"1h"}` (`for` always written) or `{"back":true}`.
  public var object: [String: Any] {
    switch self {
    case .policy(let choice): ["policy": choice.rawValue]
    case .override(let choice, let length): ["override": choice.rawValue, "for": length.rawValue]
    case .back: ["back": true]
    }
  }
}
