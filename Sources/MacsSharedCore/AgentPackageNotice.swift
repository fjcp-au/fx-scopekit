import Foundation

/// The notice an agent's row carries under the agent packages (fx-agents-arch
/// `docs/2026-11-27-agent-packages-design.md`, fx-microprotocol `docs/agent-packages.md`): a
/// file agent whose file is gone, a second package with an existing stamp, or the folder
/// agent that lost a name clash. The summary's `lost`, `copy` and `clash` say which; one row
/// carries one notice.
///
/// The one implementation of the words and the menu: the Mac's sidebar and the phone's list
/// draw the row's name from `displayName(of:)`, its mark (a broken link for a lost agent) by
/// the case, and the context menu from `actions`. What each action does is the app's, through the
/// harness's requests (`relink`, `repair`, `rename-conversation`, ...).
public enum AgentPackageNotice: String, Hashable, Sendable, CaseIterable {
  /// A file agent whose file is gone and found nowhere (`notes.md (lost)`): still runs when
  /// opened, with its file shown as missing.
  case lost
  /// A second package with a stamp another already has: the agent is the other one.
  case copy
  /// The folder agent that lost a name clash: no name to answer to, reached by its stamp
  /// until renamed.
  case clash

  /// The notice for the summary's flags, or nil when it has none. Lost wins over copy, copy
  /// over clash, should a harness ever send two.
  public init?(lost: Bool, copy: Bool, clash: Bool) {
    if lost {
      self = .lost
    } else if copy {
      self = .copy
    } else if clash {
      self = .clash
    } else {
      return nil
    }
  }

  /// What follows the name on the row: `(lost)`, `(copy)`, `(name clash)`.
  public var suffix: String {
    switch self {
    case .lost: "(lost)"
    case .copy: "(copy)"
    case .clash: "(name clash)"
    }
  }

  /// The row's name with the notice's suffix: `notes.md (lost)`.
  public func displayName(of name: String) -> String { "\(name) \(suffix)" }

  /// The sentence under or beside the row, for a detail view or a help tag.
  public var message: String {
    switch self {
    case .lost: "The file this agent was for is gone, and no file was found for it."
    case .copy: "Another package already has this agent's stamp: this one is a copy."
    case .clash:
      "Another agent has this name, so this one answers to its stamp until it is renamed."
    }
  }

  /// The context menu's actions for a row with this notice, in order.
  public var actions: [AgentPackageAction] {
    switch self {
    case .lost: [.lookAgain, .reattachToFile, .makeFolderAgent]
    case .copy: [.makeNewAgentFromCopy, .delete]
    case .clash: [.rename]
    }
  }
}

/// A context-menu action on a row with a notice. The titles are the design's.
public enum AgentPackageAction: String, Hashable, Sendable, CaseIterable {
  /// Has the harness look again for the file (a `rescan` of the microspace: the ladder runs at the scan).
  case lookAgain
  /// A picker, starting in the agent's folder; the package moves beside the chosen file, which
  /// mustn't have an agent already (`relink`).
  case reattachToFile
  /// Renames the package `<old-name>-agent.agent` and removes its `about`.
  case makeFolderAgent
  /// Gives a copy a new stamp, so it is an agent of its own.
  case makeNewAgentFromCopy
  /// Moves the package to the Bin (the Finder can put it back).
  case delete
  /// Renames the agent (a clash's loser takes a name of its own).
  case rename

  /// The menu item's title.
  public var title: String {
    switch self {
    case .lookAgain: "Look Again"
    case .reattachToFile: "Reattach to File…"
    case .makeFolderAgent: "Make It a Folder Agent"
    case .makeNewAgentFromCopy: "Make a New Agent from This Copy"
    case .delete: "Move to Bin"
    case .rename: "Rename…"
    }
  }
}
