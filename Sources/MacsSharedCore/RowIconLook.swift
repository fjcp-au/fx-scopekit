import Foundation

/// How a navigation row's icon looks (row icons design, 30 Nov 2026, item 232958): the shape
/// says what the row is, the rest says its state. The tables are `AgentStatus.look` and
/// `WorkerStatus.look`, so the Mac and the phone draw the same icon. Platform-neutral:
/// MacsShared's `RowIconLayer` draws it.
public struct RowIconLook: Sendable, Equatable {
  /// What the row is: an agent is a sparkle, a worker (a shell today) a cog.
  public enum Shape: Sendable, Equatable { case sparkle, cog }

  /// Solid, or a stroke with no fill (dormant, queued, skipped).
  public enum Fill: Sendable, Equatable { case solid, outline }

  /// How it moves while it is at work.
  public enum Motion: Sendable, Equatable {
    case still
    /// Pulses, and spins on kicks (`WorkingCogMotion`).
    case pulse
    /// Steps round once a second (a tool call), and spins on kicks.
    case tick
    /// Turns smoothly and steadily (a starting worker).
    case spin
  }

  /// A small corner symbol, in a tone of its own.
  public struct Badge: Sendable, Equatable {
    /// How it is drawn (agent and worker states design, 12-01).
    public enum Style: Sendable, Equatable {
      /// The symbol in a square, with a ring cut from the shape round the square: the style
      /// before the states design, for the symbols that carry their own circle.
      case symbol
      /// A filled disc with its symbol cut out, and a ring cut from the shape round it. The
      /// symbols `pause`, `stop`, `clock` and `exclamationmark` are drawn, bolder than the font's.
      case disc
      /// The bare symbol, with a halo of its own shape cut from the shape.
      case bare
    }

    public var symbol: String
    public var tone: StatusTone
    public var style: Style
    /// Sizes a disc's content, or a bare mark, from the preview's `Mark.scale` (1 is the usual).
    public var scale: Double

    public init(symbol: String, tone: StatusTone, style: Style = .symbol, scale: Double = 1) {
      self.symbol = symbol
      self.tone = tone
      self.style = style
      self.scale = scale
    }

    /// A disc badge.
    public static func disc(_ symbol: String, _ tone: StatusTone, scale: Double = 1) -> Badge {
      Badge(symbol: symbol, tone: tone, style: .disc, scale: scale)
    }

    /// A bare-mark badge.
    public static func bare(_ symbol: String, _ tone: StatusTone, scale: Double = 1) -> Badge {
      Badge(symbol: symbol, tone: tone, style: .bare, scale: scale)
    }
  }

  /// A file agent that is changing state, which wins over the agent's own state while it lasts
  /// (the hub's `agentEnding`).
  public enum Ending: Sendable, Equatable { case restarting, stopping }

  public var shape: Shape
  public var tone: StatusTone
  public var fill: Fill
  public var badge: Badge?
  public var motion: Motion

  public init(
    shape: Shape, tone: StatusTone, fill: Fill = .solid, badge: Badge? = nil,
    motion: Motion = .still
  ) {
    self.shape = shape
    self.tone = tone
    self.fill = fill
    self.badge = badge
    self.motion = motion
  }

  /// The look of an open, unsandboxed shell: the same, plus a yellow danger triangle (unsandboxed
  /// mark design, 12-01, item 091434). It is always `.caution` yellow, whatever the cog's tone.
  /// It marks a kind of shell, not a state, so a state's own badge (the hand, the stop) wins;
  /// an outline is an ended shell, which has nothing running outside the sandbox, so it gets none.
  public func unsandboxed() -> RowIconLook {
    guard badge == nil, fill == .solid else { return self }
    var look = self
    look.badge = .bare("exclamationmark.triangle.fill", .caution, scale: 1.2)
    return look
  }
}
