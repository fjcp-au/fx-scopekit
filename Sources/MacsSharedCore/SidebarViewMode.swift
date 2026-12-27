import Foundation

/// The sidebar's levels (fx-agents-arch backlog `20261109052158-sidebar-three-views`,
/// The user, 9 Nov; the Agents view and the always-listed microspaces, the user, 19 Nov,
/// backlog `20261119015822-scok-macs-isos-an-agents`; made cumulative by the user, 27 Nov,
/// design `2026-11-27-cumulative-filter-bar-design.md`), from least shown to most. The
/// one implementation of what each lists: the Mac's sidebar and the phone's macrospace
/// list both ask it, so the two agree. The levels are Active, Inactive, Files, Hidden
/// (the clients' words; the Files and Hidden split of the Mac's hidden files is theirs
/// too), and each lists everything the levels before it list: Active ⊂ Inactive ⊂ Files
/// ⊂ Hidden. Selected (the user, 1 Dec, backlog `20261201042437`) sits left of Active and is
/// the one level that isn't nested in the others: it lists only the selected rows and
/// the folders and microspaces above them, and hides every other row, shells included.
/// It is never the default (`standard`), and a client opts in to showing it
/// (`CumulativeFilterBar`'s `levels:`).
///
/// - **Selected**: only the selected conversation; its shells are hidden.
/// - **Sessions** (Active): only conversations with a session running and not asleep,
///   and the folders holding those.
/// - **Agents** (Inactive): every conversation that isn't asleep, ended and idle ones
///   included, and only the folders needed to place them (and every microspace): a folder
///   holding no listed conversation is left out.
/// - **Microspaces** (Files): the same conversations as Agents, with every folder and
///   microspace.
/// - **Conversations** (Hidden): everything, every conversation included, the asleep ones
///   too.
///
/// A microspace is listed in every level but Active, and the folders holding one; in
/// Active a microspace, like any folder, is listed only when it holds a listed
/// conversation (the user, 19 Nov: Active hides a microspace with no active agent, and a
/// folder holding only idle microspaces with it), unless it has a scheduled prompt (or
/// holds a microspace that has): that alone lists it. Any other folder only as above
/// (`listsContainer`).
/// Whatever the level, a conversation that is selected, has mail or asks for something
/// is always listed, asleep or not (`isKept` adds the running, ended and active-elsewhere
/// ones to Active), and their microspace and folders with them; the root and the Macromail
/// row always are. The raw values stay the old names (`sessions`, `agents`, `microspaces`,
/// `conversations`): they are stored, so a saved choice opens at the matching level.
public enum SidebarViewMode: String, CaseIterable, Hashable, Sendable, Comparable {
  case selected
  case sessions
  case agents
  case microspaces
  case conversations

  /// The default: everything listed.
  public static let standard = SidebarViewMode.conversations

  /// The levels each nested in the next, from Active to Hidden: what the filter bar
  /// shows unless a client opts in to Selected.
  public static let nestedLevels: [SidebarViewMode] = [
    .sessions, .agents, .microspaces, .conversations,
  ]

  /// Its name, on the filter bar and in the menu: Selected | Active | Inactive | Files |
  /// Hidden, each naming what the level adds.
  public var title: String {
    switch self {
    case .selected: "Selected"
    case .sessions: "Active"
    case .agents: "Inactive"
    case .microspaces: "Files"
    case .conversations: "Hidden"
    }
  }

  /// Its place in the order: Selected 0, then the Mac's ⌘1 / ⌘2 / ⌘3 / ⌘4.
  public var number: Int {
    switch self {
    case .selected: 0
    case .sessions: 1
    case .agents: 2
    case .microspaces: 3
    case .conversations: 4
    }
  }

  /// A level is less than another when it shows less (`number`).
  public static func < (lhs: SidebarViewMode, rhs: SidebarViewMode) -> Bool {
    lhs.number < rhs.number
  }

  /// What VoiceOver says for the level (the filter bar's value, under the label "Show").
  public var accessibilityValue: String {
    switch self {
    case .selected: "The selected row only"
    case .sessions: "Active agents"
    case .agents: "Active and inactive agents"
    case .microspaces: "Agents and files"
    case .conversations: "Everything, hidden too"
    }
  }

  /// A saved value (its raw value, e.g. `sidebar-view = "sessions"`); the default when
  /// absent or not one of the cases.
  public init(saved value: String?) {
    self = value.flatMap(SidebarViewMode.init(rawValue:)) ?? .standard
  }

  /// What a conversation's row needs to say for the levels to decide on it.
  public struct Conversation: Hashable, Sendable {
    /// A session is running for it (here, or the harness runs it unwatched).
    public var isRunning: Bool
    /// Its session exited or failed to start, and the row still says so.
    public var hasEnded: Bool
    /// It is active in another app.
    public var isActiveElsewhere: Bool
    /// It has mail not yet delivered to it.
    public var hasMail: Bool
    /// It is the selected row.
    public var isSelected: Bool
    /// Its session is asleep (MICA at its prompt, treating the user as away; or a shell
    /// The user labelled paused; "paused" is the wire word, "asleep" the shown one).
    public var isPaused: Bool
    /// Its session asks for something: an answer or an approval.
    public var isAsking: Bool
    /// It has a reminder pending: `AgentFilter.active` lists it unless it is idle or asleep
    /// and idle agents are hidden (000130).
    public var hasReminders: Bool
    /// A shell beneath it is running a command (`busy`): `AgentFilter.active` lists it, idle
    /// or not, and its shell row with it (042144).
    public var hasRunningShell: Bool
    /// It is idle (`AgentStatus.isIdle`), set by the app once it has rested for
    /// `AgentFilter.idleLinger`: Active hides it unless `showsIdle` (003050). False keeps
    /// the old rule.
    public var isIdle: Bool
    /// Its icon is red (`AgentStatus.waitingOnYou`): `AgentFilter.attention` lists it
    /// (083816). Not `needsAttention`, which means waiting or approval.
    public var waitingOnYou: Bool
    /// The human starred it (103948): `AgentFilter` lists it at every level but Selected, whatever its
    /// state. The old sidebar levels ignore it.
    public var isStarred: Bool

    public init(
      isRunning: Bool, hasEnded: Bool = false, isActiveElsewhere: Bool = false,
      hasMail: Bool = false, isSelected: Bool = false, isPaused: Bool = false,
      isAsking: Bool = false, hasReminders: Bool = false, hasRunningShell: Bool = false,
      isIdle: Bool = false, waitingOnYou: Bool = false, isStarred: Bool = false
    ) {
      self.isStarred = isStarred
      self.waitingOnYou = waitingOnYou
      self.isIdle = isIdle
      self.hasReminders = hasReminders
      self.hasRunningShell = hasRunningShell
      self.isRunning = isRunning
      self.hasEnded = hasEnded
      self.isActiveElsewhere = isActiveElsewhere
      self.hasMail = hasMail
      self.isSelected = isSelected
      self.isPaused = isPaused
      self.isAsking = isAsking
    }

    /// Listed in Active and every level after it: running, ended or failed, active
    /// elsewhere, with mail, or selected.
    public var isKept: Bool {
      isRunning || hasEnded || isActiveElsewhere || hasMail || isSelected
    }

    /// An asleep conversation is still listed below Hidden while it is selected, has mail
    /// or asks for something.
    public var staysListedAsleep: Bool {
      !keepReasons(countingShell: false).isEmpty
    }

    /// Why an asleep conversation stays listed, in the order selected, asking, mail,
    /// running shell: the one place the rule lives (`staysListedAsleep` and
    /// `AgentFilter.staysListedReasons` read it). A running shell counts only for
    /// the Active filter (`countingShell`); the sidebar levels ignore it. Not gated on `isPaused`.
    func keepReasons(countingShell: Bool) -> [AgentFilter.Reason] {
      var reasons: [AgentFilter.Reason] = []
      if isSelected { reasons.append(.selected) }
      if isAsking { reasons.append(.asking) }
      if hasMail { reasons.append(.hasMail) }
      if countingShell && hasRunningShell { reasons.append(.hasRunningShell) }
      return reasons
    }
  }

  /// Whether the level lists a conversation's row; each level lists what the one before
  /// it lists. Active: the ones `isKept` and the ones asking, leaving out an asleep one unless it's
  /// selected, has mail, or asks for something (the user, 11 Nov). Inactive and Files: every
  /// one, with the same exception for an asleep one. Hidden: every one.
  public func lists(_ conversation: Conversation) -> Bool {
    switch self {
    case .selected: conversation.isSelected
    case .conversations: true
    case .agents, .microspaces:
      !conversation.isPaused || conversation.staysListedAsleep
    case .sessions:
      (conversation.isKept || conversation.isAsking)
        && (!conversation.isPaused || conversation.staysListedAsleep)
    }
  }

  /// Whether the level lists a shell or a worker that belongs to a listed agent
  /// (`isActive`: it is busy or running now): Active lists only the active ones, every
  /// other level all of them.
  public func listsChild(isActive: Bool) -> Bool {
    switch self {
    case .selected: false
    case .sessions: isActive
    case .agents, .microspaces, .conversations: true
    }
  }

  /// Whether the level lists a folder or a microspace, given whether a conversation it
  /// lists is at or below it, whether a microspace is at or below it, and whether it is a
  /// microspace. In Active a microspace and a folder alike are listed only when they
  /// hold a listed conversation (so an idle microspace is hidden, and a folder holding
  /// only idle microspaces with it); `holdingMicrospace` and `isMicrospace` don't matter
  /// there, except that a schedule (`hasSchedule`) lists it alone. In Inactive, Files and Hidden a microspace is listed always, and so is a
  /// folder holding one (or the microspace would have no parent row); any other folder
  /// only when it holds a listed conversation in Inactive, and always in Files and
  /// Hidden.
  ///
  /// `hasSchedule` (default false): the container is a microspace with a scheduled prompt,
  /// or a folder holding one. In Active that alone lists it; no other level changes.
  public func listsContainer(
    holdingListed: Bool, holdingMicrospace: Bool, isMicrospace: Bool, hasSchedule: Bool = false
  ) -> Bool {
    switch self {
    case .selected: return holdingListed
    case .sessions: return holdingListed || hasSchedule
    case .agents: return isMicrospace || holdingMicrospace || holdingListed
    case .microspaces, .conversations: return true
    }
  }

  /// A folder's rule (not a microspace): the one before microspaces always showed.
  @available(
    *, deprecated,
    message:
      "say what it holds and whether it is a microspace: listsContainer(holdingListed:holdingMicrospace:isMicrospace:)"
  )
  public func listsContainer(holdingListed: Bool) -> Bool {
    listsContainer(holdingListed: holdingListed, holdingMicrospace: false, isMicrospace: false)
  }
}
