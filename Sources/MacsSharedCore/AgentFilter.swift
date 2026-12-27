import Foundation

/// The filter of FXMacroscope's navigation panel (backlog 034051, after design
/// `2026-12-02-panel-drag-and-filter-design`):
/// Selected, Attention, Active, All Agents or All Files.
/// Files list only at All Files (and a selected one, whatever the level): see `listsFile`.
/// The predicates are `SidebarViewMode`'s `selected`, `sessions` and `agents` levels, except
/// that an asleep agent shows under All Agents and All Files only (and a selected one, one
/// with mail or one asking, whatever the level). The raw values are stored by name.
public enum AgentFilter: String, CaseIterable, Hashable, Sendable, Comparable {
  /// Only the selected row and the folders above it; its shells are hidden.
  case selected
  /// Only the agents whose icon is red (`AgentStatus.waitingOnYou`), and the selected row.
  /// No file can need attention yet, so none lists (083816). Second in the order (145200).
  case attention
  /// Agents with a session running, ended or active elsewhere, with mail, or asking, and
  /// every red agent (`waitingOnYou`, 082750); and the folders holding those. Asleep ones
  /// only when selected, with mail or asking, or red.
  case active
  /// Every agent, asleep ones too, and every microspace; no files. Its raw value is
  /// `allAgents`: the old `all` was the level that listed files, now `allFiles`.
  case all = "allAgents"
  /// Every agent and every file and folder, except hidden ones unless the app shows them.
  case allFiles

  /// The default: everything listed.
  public static let standard = AgentFilter.allFiles

  /// Its name on the segmented control and in the menu.
  public var title: String {
    switch self {
    case .selected: "Selected"
    case .attention: "Attention"
    case .active: "Active"
    case .all: "All Agents"
    case .allFiles: "All Files"
    }
  }

  /// Its place in the order: the Mac's ⌘0 to ⌘4.
  public var number: Int {
    switch self {
    case .selected: 0
    case .attention: 1
    case .active: 2
    case .all: 3
    case .allFiles: 4
    }
  }

  public static func < (lhs: AgentFilter, rhs: AgentFilter) -> Bool {
    lhs.number < rhs.number
  }

  /// What VoiceOver says for the level.
  public var accessibilityValue: String {
    switch self {
    case .selected: "The selected row only"
    case .active: "Active agents"
    case .all: "All agents, asleep ones too"
    case .allFiles: "All agents, files and folders"
    case .attention: "Agents that need you"
    }
  }

  /// A saved value (its raw value); the default when absent or not one of the cases. It reads
  /// the new values, then an old stored level (`SidebarViewMode`) through `init(mode:)`, so
  /// an old `sessions` stays Active. A saved `all` (the old All, which listed files) is All
  /// Files.
  public init(saved value: String?) {
    if value == "all" {
      self = .allFiles
      return
    }
    self =
      value.flatMap(AgentFilter.init(rawValue:))
      ?? value.flatMap(SidebarViewMode.init(rawValue:)).map(AgentFilter.init(mode:)) ?? .standard
  }

  /// The filter an old sidebar level maps to: Selected and Active keep theirs; Inactive,
  /// Files and Hidden are All Files.
  public init(mode: SidebarViewMode) {
    switch mode {
    case .selected: self = .selected
    case .sessions: self = .active
    case .agents, .microspaces, .conversations: self = .allFiles
    }
  }

  /// What an agent's row needs to say for the filter to decide on it.
  public typealias Conversation = SidebarViewMode.Conversation

  /// How long an agent that has just gone idle stays under Active before it hides
  /// (003050, D2): one value for both apps.
  public static let idleLinger: TimeInterval = 30

  /// Whether the filter lists an agent's row. `showsIdle` (Active only, default false) lists
  /// idle agents too, asleep ones included (003050); the other filters ignore it. A starred
  /// agent is listed at every filter but Selected, whatever its state (103948, 175646).
  public func lists(_ conversation: Conversation, showsIdle: Bool = false) -> Bool {
    if conversation.isStarred && self != .selected { return true }
    return switch self {
    case .selected: conversation.isSelected
    case .attention: conversation.waitingOnYou || conversation.isSelected
    case .all, .allFiles: true
    case .active:
      // A red agent lists, whatever else is true, so Attention nests inside Active
      // (082750). A running shell is real work, so it lists an idle agent. A reminder lists
      // an agent only when idle agents are shown, or it is neither idle nor asleep (000130).
      conversation.waitingOnYou || conversation.hasRunningShell
        || (conversation.hasReminders
          && (showsIdle || !(conversation.isIdle || conversation.isPaused)))
        || ((conversation.isKept || conversation.isAsking)
          && (showsIdle || !(conversation.isIdle || conversation.isPaused)
            || conversation.staysListedAsleep))
    }
  }

  /// Why an asleep agent stays listed under Active (122247). A starred one is listed by
  /// `lists` before these reasons are asked, so it has none of its own.
  public enum Reason: Equatable, Hashable, Sendable {
    case selected
    case asking
    case hasMail
    /// No longer returned: a reminder alone does not keep an idle or asleep agent listed
    /// (000130). Kept because macs switches on it.
    case hasReminder
    /// A shell beneath it is running a command (`busy`) (042144).
    case hasRunningShell
  }

  /// Why an asleep agent is kept in the Active list, in the order selected, asking, mail,
  /// running shell; empty for an awake agent (only an asleep one shows a reason) and for an asleep
  /// one the filter drops. It reads the rule `lists` and `staysListedAsleep` use, so the
  /// reason and the rule cannot drift. It covers any idle agent kept while idle agents are
  /// hidden, and is empty when `showsIdle` (003050). A red agent is listed with no reason:
  /// its icon already says why (082750).
  public static func staysListedReasons(_ conversation: Conversation, showsIdle: Bool = false)
    -> [Reason]
  {
    guard !showsIdle, conversation.isIdle || conversation.isPaused else { return [] }
    return conversation.keepReasons(countingShell: true)
  }

  /// Whether the filter lists a shell or a worker that belongs to a listed agent
  /// (`isActive`: busy or running now): Active lists the active ones and the red ones, All
  /// every one, Attention only the red ones (`waitingOnYou`).
  public func listsChild(isActive: Bool, waitingOnYou: Bool = false) -> Bool {
    switch self {
    case .selected: false
    case .attention: waitingOnYou
    case .active: isActive || waitingOnYou
    case .all, .allFiles: true
    }
  }

  /// Whether the filter lists a file or a plain folder's file row: only a selected one at
  /// Selected, Active and All Agents; at All Files every one, hidden ones (dot-files and
  /// git-ignored) only when `showsHidden`.
  public func listsFile(isSelected: Bool = false, isHidden: Bool = false, showsHidden: Bool = false)
    -> Bool
  {
    if isSelected { return true }
    return self == .allFiles && (!isHidden || showsHidden)
  }

  /// Whether the filter lists a folder or a microspace, as `SidebarViewMode.listsContainer`
  /// does for the matching levels: Selected and Active only when it holds a listed agent (in
  /// Active a scheduled prompt, `hasSchedule`, alone lists a microspace); All lists a
  /// microspace always, a folder holding one, and a folder holding a listed agent. It is for
  /// the agent tree, plus a folder holding a listed file (`holdingListedFile`): below All
  /// Files only a selected file lists, and its folders list with it. A hidden folder
  /// (`isHidden`) holding a listed agent or file lists at every level, whatever `showsHidden`
  /// (the app dims it); one holding nothing listed lists only at All Files with `showsHidden`.
  public func listsContainer(
    holdingListed: Bool, holdingMicrospace: Bool, isMicrospace: Bool, hasSchedule: Bool = false,
    holdingListedFile: Bool = false, isHidden: Bool = false, showsHidden: Bool = false
  ) -> Bool {
    let holdsListed = holdingListed || holdingListedFile
    let listed: Bool
    switch self {
    case .selected, .attention: listed = holdsListed
    case .active: listed = holdsListed || hasSchedule
    case .all, .allFiles: listed = isMicrospace || holdingMicrospace || holdsListed
    }
    if isHidden && !holdsListed { return self == .allFiles && showsHidden && listed }
    return listed
  }
}
