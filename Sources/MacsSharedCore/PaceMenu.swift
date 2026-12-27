import Foundation

/// The Pace menu, opened by tapping or clicking the Pace line (arch's
/// `docs/2026-11-28-pace-to-quota-design.md`, "What the apps show"): the policies, the override
/// lengths, and Back to Policy. Pure: titles (title style, `docs/ui-label-capitalization.md`),
/// which is current, and the `PacingChange` each item sends with `HarnessClient.setPacing`. Every
/// item is a valid request, so a bad one can't be built.
public struct PaceMenu: Equatable, Sendable {
  /// One item: a title and the change it sends.
  public struct Item: Equatable, Sendable {
    public var title: String
    public var change: PacingChange
    /// The policy chosen: a checkmark. Always false for an override group's length items: the
    /// wire has no length, so the group carries the mark.
    public var isCurrent: Bool
  }

  /// The override's lengths for one policy: a submenu, or a row of buttons.
  public struct OverrideGroup: Equatable, Sendable {
    public var title: String
    public var choice: PaceChoice
    /// The override standing is this policy.
    public var isCurrent: Bool
    public var items: [Item]
  }

  /// The submenu's title.
  public static let overrideTitle = "Override"

  /// Choose the policy; it stays. In wire order.
  public var policies: [Item]
  /// A policy for a while, each in the lengths (30 minutes, 1 hour, until the reset). The group
  /// of the policy already chosen is listed too, though an override of it changes nothing: an app
  /// may leave it out.
  public var overrides: [OverrideGroup]
  /// Back to Policy: only while an override stands.
  public var back: Item?

  /// The menu for the state `pacing`: nil, or an event with no policy, marks none current, and
  /// offers no Back.
  public init(_ pacing: Pacing? = nil) {
    let policy = pacing?.policy
    let override = pacing?.override
    policies = PaceChoice.allCases.map {
      Item(title: $0.title, change: .policy($0), isCurrent: policy == $0.policy)
    }
    overrides = PaceChoice.allCases.map { choice in
      OverrideGroup(
        title: choice.title, choice: choice, isCurrent: override?.policy == choice.policy,
        items: PaceLength.allCases.map {
          Item(
            title: $0.title, change: .override(choice, for: $0), isCurrent: false)
        })
    }
    back = override == nil ? nil : Item(title: "Back to Policy", change: .back, isCurrent: false)
  }
}

extension PaceChoice {
  /// The menu's title (title style): the policy's name.
  public var title: String {
    switch self {
    case .finish: "Finish the Window"
    case .economy: "Economy"
    case .maximum: "Maximum"
    case .off: "Off"
    }
  }

  /// A short name for a status line: `Finish`, `Economy`, `Maximum`, `Off`.
  public var name: String {
    switch self {
    case .finish: "Finish"
    case .economy: "Economy"
    case .maximum: "Maximum"
    case .off: "Off"
    }
  }
}

extension PaceLength {
  /// The menu's title (title style).
  public var title: String {
    switch self {
    case .thirtyMinutes: "30 Minutes"
    case .oneHour: "1 Hour"
    case .untilReset: "Until the 5-Hour Reset"
    }
  }
}
