import MacsSharedCore
import Testing

/// The sidebar's four levels: what each lists (each level everything the one before it
/// lists), the always-listed rows, and the stored values.
@Suite struct SidebarViewModeTests {
  typealias Row = SidebarViewMode.Conversation

  @Test func theyRunFromLeastShownToMost() {
    #expect(SidebarViewMode.nestedLevels == [.sessions, .agents, .microspaces, .conversations])
    #expect(SidebarViewMode.nestedLevels.map(\.number) == [1, 2, 3, 4])
    #expect(
      SidebarViewMode.nestedLevels.map(\.title)
        == ["Active", "Inactive", "Files", "Hidden"])
    #expect(SidebarViewMode.standard == .conversations)
    #expect(SidebarViewMode.sessions < .agents)
    #expect(SidebarViewMode.agents < .microspaces)
    #expect(SidebarViewMode.microspaces < .conversations)
    #expect(!(SidebarViewMode.conversations < .conversations))
    #expect(SidebarViewMode.nestedLevels.sorted() == SidebarViewMode.nestedLevels)
  }

  @Test func selectedIsFirstAndNeverTheDefault() {
    #expect(SidebarViewMode.allCases == [.selected] + SidebarViewMode.nestedLevels)
    #expect(SidebarViewMode.selected.number == 0)
    #expect(SidebarViewMode.selected.title == "Selected")
    #expect(SidebarViewMode.selected.accessibilityValue == "The selected row only")
    #expect(SidebarViewMode.selected < .sessions)
    #expect(SidebarViewMode.allCases.sorted() == SidebarViewMode.allCases)
    #expect(SidebarViewMode.standard == .conversations)
    #expect(SidebarViewMode(saved: "selected") == .selected)
    #expect(SidebarViewMode(saved: nil) == .conversations)
  }

  /// Selected lists only a selected row (asleep or not), its shells never, and a folder or
  /// microspace only when it holds one.
  @Test func selectedListsOnlyTheSelectedRowAndItsAncestors() {
    let mode = SidebarViewMode.selected
    #expect(mode.lists(Row(isRunning: false, isSelected: true)))
    #expect(mode.lists(Row(isRunning: true, isSelected: true, isPaused: true)))
    for other in [
      Row(isRunning: true), Row(isRunning: false, hasEnded: true),
      Row(isRunning: false, hasMail: true), Row(isRunning: true, isAsking: true),
      Row(isRunning: false, isActiveElsewhere: true),
    ] {
      #expect(!mode.lists(other), "\(other)")
    }
    #expect(!mode.listsChild(isActive: true))
    #expect(!mode.listsChild(isActive: false))
    for holdingMicrospace in [false, true] {
      for isMicrospace in [false, true] {
        #expect(
          !mode.listsContainer(
            holdingListed: false, holdingMicrospace: holdingMicrospace, isMicrospace: isMicrospace))
        #expect(
          mode.listsContainer(
            holdingListed: true, holdingMicrospace: holdingMicrospace, isMicrospace: isMicrospace))
      }
    }
  }

  @Test func theyHaveAccessibilityValues() {
    #expect(
      SidebarViewMode.nestedLevels.map(\.accessibilityValue) == [
        "Active agents", "Active and inactive agents", "Agents and files",
        "Everything, hidden too",
      ])
  }

  /// An inactive agent shows from Inactive on, and stays under Files (the phone's Files
  /// used to drop it).
  @Test func inactiveListsAnInactiveConversationAndEveryLevelAfter() {
    #expect(SidebarViewMode.conversations.lists(Row(isRunning: false)))
    #expect(SidebarViewMode.agents.lists(Row(isRunning: false)))
    #expect(SidebarViewMode.microspaces.lists(Row(isRunning: false)))
    #expect(!SidebarViewMode.sessions.lists(Row(isRunning: false)))
  }

  /// Every combination of what a row can say: a level lists all the level before it lists.
  @Test func eachLevelListsWhatTheOneBeforeItLists() {
    let bools = [false, true]
    var rows: [Row] = []
    for running in bools { for ended in bools { for elsewhere in bools { for mail in bools {
      for selected in bools { for asleep in bools { for asking in bools {
        rows.append(
          Row(
            isRunning: running, hasEnded: ended, isActiveElsewhere: elsewhere, hasMail: mail,
            isSelected: selected, isPaused: asleep, isAsking: asking))
      } } }
    } } } }
    #expect(rows.count == 128)
    let levels = SidebarViewMode.nestedLevels
    for (lower, higher) in zip(levels, levels.dropFirst()) {
      for row in rows where lower.lists(row) {
        #expect(higher.lists(row), "\(lower) then \(higher): \(row)")
      }
    }
    for row in rows { #expect(SidebarViewMode.conversations.lists(row)) }
  }

  /// An asleep agent that is selected, has mail or asks is listed at every level; one that
  /// is just asleep only at Hidden.
  @Test func anAsleepAgentIsHiddenUnlessKept() {
    let asleep = Row(isRunning: true, isPaused: true)
    for mode in [SidebarViewMode.sessions, .agents, .microspaces] {
      #expect(!mode.lists(asleep), "\(mode)")
      #expect(!mode.lists(Row(isRunning: false, isPaused: true)), "\(mode)")
    }
    #expect(SidebarViewMode.conversations.lists(asleep))
    for kept in [
      Row(isRunning: false, isSelected: true, isPaused: true),
      Row(isRunning: false, hasMail: true, isPaused: true),
      Row(isRunning: false, isPaused: true, isAsking: true),
    ] {
      #expect(kept.staysListedAsleep)
      for mode in SidebarViewMode.nestedLevels { #expect(mode.lists(kept), "\(mode): \(kept)") }
    }
    #expect(!asleep.staysListedAsleep)
  }

  /// A shell or a worker follows its agent: Active lists the active ones, the rest all.
  @Test func childrenAreAllListedBeyondActive() {
    #expect(SidebarViewMode.sessions.listsChild(isActive: true))
    #expect(!SidebarViewMode.sessions.listsChild(isActive: false))
    for mode in [SidebarViewMode.agents, .microspaces, .conversations] {
      #expect(mode.listsChild(isActive: true), "\(mode)")
      #expect(mode.listsChild(isActive: false), "\(mode)")
    }
  }

  @Test func everyViewListsARunningConversation() {
    for mode in SidebarViewMode.nestedLevels { #expect(mode.lists(Row(isRunning: true))) }
  }

  @Test(arguments: [
    Row(isRunning: false, hasEnded: true),
    Row(isRunning: false, isActiveElsewhere: true),
    Row(isRunning: false, hasMail: true),
    Row(isRunning: false, isSelected: true),
  ])
  func everyViewListsAKeptConversation(_ row: Row) {
    #expect(row.isKept)
    for mode in SidebarViewMode.nestedLevels { #expect(mode.lists(row), "\(mode)") }
  }

  /// Inactive lists every conversation that isn't asleep, ended and idle ones too.
  @Test func agentsListsEveryAwakeConversation() {
    let rows = [
      Row(isRunning: false), Row(isRunning: false, hasEnded: true), Row(isRunning: true),
    ]
    for row in rows { #expect(SidebarViewMode.agents.lists(row), "\(row)") }
    #expect(!SidebarViewMode.agents.lists(Row(isRunning: true, isPaused: true)))
  }

  /// A folder is listed only when it holds a listed conversation, in Sessions and
  /// Agents; Microspaces and Conversations list every one.
  @Test func onlySessionsAndAgentsHideAnIdleFolder() {
    func folder(_ mode: SidebarViewMode, listed: Bool) -> Bool {
      mode.listsContainer(holdingListed: listed, holdingMicrospace: false, isMicrospace: false)
    }
    for mode in [SidebarViewMode.sessions, .agents] {
      #expect(!folder(mode, listed: false), "\(mode)")
      #expect(folder(mode, listed: true), "\(mode)")
    }
    for mode in [SidebarViewMode.microspaces, .conversations] {
      #expect(folder(mode, listed: false), "\(mode)")
      #expect(folder(mode, listed: true), "\(mode)")
    }
  }

  /// A microspace is listed in Agents, Microspaces and Conversations, holding a listed
  /// conversation or not.
  @Test(arguments: SidebarViewMode.nestedLevels.filter { $0 != .sessions })
  func aMicrospaceIsListedBeyondSessions(_ mode: SidebarViewMode) {
    for listed in [false, true] {
      #expect(mode.listsContainer(holdingListed: listed, holdingMicrospace: false, isMicrospace: true))
    }
  }

  /// Sessions (Active) lists a microspace only when it holds a listed conversation: an
  /// idle one is hidden, one with a live session is shown.
  @Test func anIdleMicrospaceIsHiddenInSessions() {
    #expect(
      !SidebarViewMode.sessions.listsContainer(
        holdingListed: false, holdingMicrospace: false, isMicrospace: true))
    #expect(
      SidebarViewMode.sessions.listsContainer(
        holdingListed: true, holdingMicrospace: false, isMicrospace: true))
  }

  /// A folder holding a microspace is listed beyond Sessions even with no listed
  /// conversation below it: the microspace needs its parent row.
  @Test(arguments: SidebarViewMode.nestedLevels.filter { $0 != .sessions })
  func aFolderHoldingAMicrospaceIsListedBeyondSessions(_ mode: SidebarViewMode) {
    #expect(mode.listsContainer(holdingListed: false, holdingMicrospace: true, isMicrospace: false))
    #expect(mode.listsContainer(holdingListed: true, holdingMicrospace: true, isMicrospace: false))
  }

  /// A folder holding only idle microspaces drops out of Sessions; with a live one below
  /// it, it stays.
  @Test func aFolderOfIdleMicrospacesIsHiddenInSessions() {
    #expect(
      !SidebarViewMode.sessions.listsContainer(
        holdingListed: false, holdingMicrospace: true, isMicrospace: false))
    #expect(
      SidebarViewMode.sessions.listsContainer(
        holdingListed: true, holdingMicrospace: true, isMicrospace: false))
  }

  /// A scheduled prompt alone lists a microspace in Sessions, and a folder holding one;
  /// no other level changes, and without a schedule nothing does.
  @Test func aScheduleAloneListsAMicrospaceInSessions() {
    for isMicrospace in [true, false] {
      #expect(
        !SidebarViewMode.sessions.listsContainer(
          holdingListed: false, holdingMicrospace: true, isMicrospace: isMicrospace))
      #expect(
        SidebarViewMode.sessions.listsContainer(
          holdingListed: false, holdingMicrospace: true, isMicrospace: isMicrospace,
          hasSchedule: true))
    }
    for mode in SidebarViewMode.allCases where mode != .sessions {
      for listed in [false, true] {
        for held in [false, true] {
          #expect(
            mode.listsContainer(
              holdingListed: listed, holdingMicrospace: held, isMicrospace: true,
              hasSchedule: true)
              == mode.listsContainer(
                holdingListed: listed, holdingMicrospace: held, isMicrospace: true))
        }
      }
    }
  }

  /// The old call is a folder's rule: nothing a client wrote against it changes.
  @available(*, deprecated)
  @Test func theOldCallIsAFoldersRule() {
    for mode in SidebarViewMode.nestedLevels {
      for holding in [false, true] {
        #expect(
          mode.listsContainer(holdingListed: holding)
            == mode.listsContainer(
              holdingListed: holding, holdingMicrospace: false, isMicrospace: false))
      }
    }
    #expect(!SidebarViewMode.sessions.listsContainer(holdingListed: false))
  }

  /// Every level but Hidden leaves out an asleep session unless it's selected, has mail
  /// or asks (the user, 11 Nov; moved to Hidden, 27 Nov).
  @Test func onlyHiddenListsAnAsleepSession() {
    let paused = Row(isRunning: true, isPaused: true)
    #expect(!SidebarViewMode.sessions.lists(paused))
    #expect(!SidebarViewMode.agents.lists(paused))
    #expect(!SidebarViewMode.microspaces.lists(paused))
    #expect(SidebarViewMode.conversations.lists(paused))
    for kept in [
      Row(isRunning: true, isSelected: true, isPaused: true),
      Row(isRunning: true, hasMail: true, isPaused: true),
      Row(isRunning: true, isPaused: true, isAsking: true),
    ] {
      for mode in SidebarViewMode.nestedLevels { #expect(mode.lists(kept), "\(kept)") }
    }
  }

  @Test func aSavedViewNotInTheCasesIsTheDefault() {
    #expect(SidebarViewMode(saved: "sessions") == .sessions)
    #expect(SidebarViewMode(saved: "active") == .standard, "retired: not read")
    #expect(SidebarViewMode.sessions.rawValue == "sessions")
    #expect(SidebarViewMode(saved: "agents") == .agents)
    #expect(SidebarViewMode.agents.rawValue == "agents")
    #expect(SidebarViewMode(saved: "microspaces") == .microspaces)
    #expect(SidebarViewMode(saved: "conversations") == .conversations)
    #expect(SidebarViewMode(saved: "all") == .standard, "retired: not read")
    #expect(SidebarViewMode(saved: "Active") == .standard)
    #expect(SidebarViewMode(saved: nil) == .standard)
  }
}
