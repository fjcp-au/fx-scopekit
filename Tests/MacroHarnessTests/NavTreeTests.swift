import Foundation
import MacsSharedCore
import Testing

@testable import MacroHarness

/// The navigation tree: the two broadcasts, the store, and the filter over a small tree.
struct NavTreeTests {
  static let rootLine =
    #"{"type":"nav-root","nodes":[{"key":"apps","kind":"folder","label":"apps","children":[{"key":"apps/macs","kind":"microspace","label":"macs","children":[],"location":"apps/macs"}]},{"key":"notes","kind":"microspace","label":"notes","children":[],"location":"notes"}]}"#
  static let notesLine =
    #"{"type":"nav-microspace","location":"notes","nodes":[{"key":"agent:2026-12-03-090000+1100-engineer","kind":"agent","label":"engineer","children":[{"key":"shell:2026-12-03-090000+1100-engineer/build","kind":"shell","label":"build","children":[],"session":"s4","shell":"build"},{"key":"reminder:p1","kind":"reminder","label":"nightly check","children":[],"id":"p1"}],"id":"2026-12-03-090000+1100-engineer","session":"s4"},{"key":"notes/docs","kind":"directory","label":"docs","children":[{"key":"file:notes/docs/plan.md","kind":"file","label":"plan.md","children":[{"key":"agent:2026-12-02-140000+1100-plan","kind":"agent","label":"plan.md","children":[],"id":"2026-12-02-140000+1100-plan"}],"path":"docs/plan.md"}]}]}"#

  private func store() throws -> NavTreeStore {
    var store = NavTreeStore()
    store.apply(try #require(NavTreeMessage(line: Self.rootLine)))
    store.apply(try #require(NavTreeMessage(line: Self.notesLine)))
    return store
  }

  @Test func theDocsExampleDecodes() throws {
    let root = try #require(NavTreeMessage(line: Self.rootLine))
    guard case .root(let nodes) = root else {
      Issue.record("not a root")
      return
    }
    #expect(nodes[0].children[0].location == "apps/macs")
    let notes = try #require(NavTreeMessage(line: Self.notesLine))
    guard case .microspace("notes", let rows) = notes else {
      Issue.record("not notes")
      return
    }
    #expect(rows[0].kind == .agent)
    #expect(rows[0].session == "s4")
    #expect(rows[0].children[0].shell == "build")
    #expect(rows[0].children[1].id == "p1")
    #expect(rows[1].children[0].path == "docs/plan.md")
  }

  @Test func anUnknownKindIsSkippedWithItsChildrenAndOtherLinesAreNil() throws {
    let line = #"{"type":"nav-microspace","location":"m","nodes":[{"key":"x","kind":"widget","label":"w","children":[{"key":"agent:a","kind":"agent","label":"a","children":[]}]},{"label":"no key"},{"key":"f","kind":"folder","label":"f","children":[{"key":"y","kind":"gizmo","label":"g"}]}]}"#
    guard case .microspace(_, let rows) = try #require(NavTreeMessage(line: line)) else { return }
    #expect(rows.map(\.key) == ["f"])
    #expect(rows[0].children.isEmpty)
    #expect(NavTreeMessage(line: #"{"type":"hello"}"#) == nil)
    #expect(NavTreeMessage(line: "nonsense") == nil)
  }

  @Test func theClientBuildsTheTreeAndTellsTheHandler() throws {
    final class Seen: @unchecked Sendable { var messages: [NavTreeMessage] = [] }
    let seen = Seen()
    let transport = DecideTests.Answering { _ in .failed("unused") }
    let client = HarnessClient(transport: transport, deliver: { _ in })
    client.onNavTree = { seen.messages.append($0) }
    client.receive(line: Self.rootLine)
    client.receive(line: Self.notesLine)
    #expect(seen.messages.count == 2)
    #expect(client.navTree.version == 2)
    #expect(client.navTree.microspaces["notes"]?.count == 2)
  }

  @Test func aRootDropsTheRowsOfAMicrospaceItNoLongerLists() throws {
    var store = try store()
    let before = store.version
    #expect(store.microspaces["notes"] != nil)
    store.apply(.root(nodes: [NavNode(key: "apps/macs", kind: .microspace, label: "macs", location: "apps/macs")]))
    #expect(store.microspaces["notes"] == nil)
    #expect(store.version > before)
  }

  @Test func theJoinedTreePutsRowsUnderTheirMicrospace() throws {
    let joined = try store().joined()
    let notes = joined.first { $0.key == "notes" }
    #expect(notes?.children.map(\.key).first == "agent:2026-12-03-090000+1100-engineer")
  }

  @Test func activeListsTheRunningAgentAndWhatHoldsIt() throws {
    let engineer = "2026-12-03-090000+1100-engineer"
    let facts = NavFacts(
      agent: { node in
        AgentFilter.Conversation(isRunning: node.id == engineer)
      }, isActive: { $0.shell == "build" })
    let keys = try store().listedKeys(.active, facts: facts)
    #expect(keys.contains("agent:" + engineer))
    #expect(keys.contains("shell:" + engineer + "/build"))
    #expect(keys.contains("reminder:p1"))
    #expect(keys.contains("notes"))
    #expect(!keys.contains("apps"))
    #expect(!keys.contains("notes/docs") && !keys.contains("file:notes/docs/plan.md"))
    #expect(!keys.contains("agent:2026-12-02-140000+1100-plan"))
  }

  @Test func activeKeepsAnIdleAgentWithABusyShellAndItsShell() throws {
    let engineer = "2026-12-03-090000+1100-engineer"
    func keys(busy: Bool, asleep: Bool = false) throws -> Set<String> {
      let facts = NavFacts(
        agent: { _ in AgentFilter.Conversation(isRunning: false, isPaused: asleep) },
        isActive: { busy && $0.shell == "build" })
      return try store().listedKeys(.active, facts: facts)
    }
    for asleep in [false, true] {
      let busy = try keys(busy: true, asleep: asleep)
      #expect(busy.contains("agent:" + engineer), "asleep \(asleep)")
      #expect(busy.contains("shell:" + engineer + "/build"), "asleep \(asleep)")
      #expect(busy.contains("notes"), "its microspace lists with it")
      let idle = try keys(busy: false, asleep: asleep)
      #expect(!idle.contains("agent:" + engineer), "an idle shell keeps nothing")
      #expect(!idle.contains("shell:" + engineer + "/build"))
    }
  }

  @Test func activeHidesAnIdleAgentUnlessIdleAgentsShow() throws {
    let engineer = "2026-12-03-090000+1100-engineer"
    let facts = NavFacts(agent: { _ in AgentFilter.Conversation(isRunning: true, isIdle: true) })
    let hidden = try store().listedKeys(.active, facts: facts)
    #expect(!hidden.contains("agent:" + engineer))
    let shown = try store().listedKeys(.active, facts: facts, showsIdle: true)
    #expect(shown.contains("agent:" + engineer))
    #expect(shown.contains("notes"), "its microspace lists with it")
  }

  @Test func attentionListsOnlyTheRedAgentItsRedShellAndWhatHoldsIt() throws {
    let engineer = "2026-12-03-090000+1100-engineer"
    func keys(red: Bool, redShell: Bool = false) throws -> Set<String> {
      let facts = NavFacts(
        agent: { node in
          AgentFilter.Conversation(isRunning: true, waitingOnYou: red && node.id == engineer)
        }, isWaitingOnYou: { redShell && $0.shell == "build" })
      return try store().listedKeys(.attention, facts: facts)
    }
    let red = try keys(red: true, redShell: true)
    #expect(red.contains("agent:" + engineer))
    #expect(red.contains("shell:" + engineer + "/build"))
    #expect(!red.contains("reminder:p1"), "a reminder is not red")
    #expect(red.contains("notes"), "its microspace lists with it")
    #expect(!red.contains("apps") && !red.contains("agent:2026-12-02-140000+1100-plan"))
    #expect(!red.contains("file:notes/docs/plan.md"), "no file lists")
    let calmShell = try keys(red: true)
    #expect(calmShell.contains("agent:" + engineer))
    #expect(!calmShell.contains("shell:" + engineer + "/build"))
    let none = try keys(red: false, redShell: true)
    #expect(!none.contains("agent:" + engineer), "a red shell under a calm agent lists nothing")
    #expect(!none.contains("notes"))
  }

  @Test func allListsEveryMicrospaceAndItsAgents() throws {
    let facts = NavFacts(agent: { _ in AgentFilter.Conversation(isRunning: false) })
    let keys = try store().listedKeys(.all, facts: facts)
    #expect(keys.isSuperset(of: ["apps", "apps/macs", "notes", "notes/docs"]))
    #expect(keys.contains("agent:2026-12-02-140000+1100-plan"))
  }

  @Test func aScheduledMicrospaceListsItsFoldersAtActive() throws {
    let facts = NavFacts(
      agent: { _ in AgentFilter.Conversation(isRunning: false) },
      hasSchedule: { $0 == "apps/macs" })
    let keys = try store().listedKeys(.active, facts: facts)
    #expect(keys == ["apps", "apps/macs"])
  }

  @Test func aSelectedShellListsItsAgentAndAncestors() throws {
    let engineer = "agent:2026-12-03-090000+1100-engineer"
    let facts = NavFacts(
      agent: { _ in AgentFilter.Conversation(isRunning: false) },
      isSelected: { $0.kind == .shell })
    let keys = try store().listedKeys(.selected, facts: facts)
    #expect(keys == ["notes", engineer, "shell:2026-12-03-090000+1100-engineer/build"])
  }

  @Test func aSelectedFileListsItsFoldersAndNothingElse() throws {
    let facts = NavFacts(
      agent: { _ in AgentFilter.Conversation(isRunning: false) },
      isSelected: { $0.key == "file:notes/docs/plan.md" })
    let keys = try store().listedKeys(.selected, facts: facts)
    #expect(keys.isSuperset(of: ["file:notes/docs/plan.md", "notes/docs", "notes"]))
    #expect(!keys.contains("apps/macs"))
  }

  // MARK: Levels (nav-levels)

  static let levelLine =
    #"{"type":"nav-level","key":"notes","nodes":[{"key":"notes/.git","kind":"directory","label":".git","children":[],"hidden":true},{"key":"terminal:s9","kind":"terminal","label":"zsh","children":[],"session":"s9"},{"key":"notes/docs","kind":"directory","label":"docs","children":[]}],"more":3}"#

  @Test func aLevelDecodesWithHiddenAndTerminalRows() throws {
    guard case .level(let level) = try #require(NavTreeMessage(line: Self.levelLine)) else {
      Issue.record("not a level")
      return
    }
    #expect(level.key == "notes")
    #expect(level.more == 3)
    #expect(!level.missing)
    #expect(level.denied == nil)
    #expect(level.nodes[0].hidden)
    #expect(!level.nodes[2].hidden)
    #expect(level.nodes[1].kind == .terminal)
    #expect(level.nodes[1].session == "s9")
  }

  @Test func aFileRowsLinkDecodesAndIsOptional() throws {
    let line =
      #"{"type":"nav-level","key":"notes","nodes":[{"key":"file:notes/latest","kind":"file","label":"latest","path":"latest","link":{"to":"/Users/me/Development/fx-agents/notes/docs","key":"notes/docs","folder":true}},{"key":"file:notes/out","kind":"file","label":"out","path":"out","link":{"to":"/tmp/elsewhere"}},{"key":"file:notes/broken","kind":"file","label":"broken","path":"broken","link":{"to":"/Users/me/gone","gone":true}},{"key":"file:notes/alias","kind":"file","label":"alias","path":"alias","link":{}},{"key":"file:notes/plain","kind":"file","label":"plain","path":"plain"},{"key":"file:notes/odd","kind":"file","label":"odd","path":"odd","link":"x"}],"more":0}"#
    guard case .level(let level) = try #require(NavTreeMessage(line: line)) else {
      Issue.record("not a level")
      return
    }
    let nodes = level.nodes
    #expect(
      nodes[0].link
        == NavLink(
          to: "/Users/me/Development/fx-agents/notes/docs", key: "notes/docs", folder: true))
    #expect(nodes[1].link == NavLink(to: "/tmp/elsewhere"), "outside: `to` alone")
    #expect(nodes[1].link?.key == nil && nodes[1].link?.folder == false)
    #expect(nodes[2].link == NavLink(to: "/Users/me/gone", gone: true))
    #expect(nodes[3].link == NavLink(), "an alias that holds no path: `to` absent")
    #expect(nodes[3].link?.to == nil)
    #expect(nodes[4].link == nil, "no link")
    #expect(nodes[5].link == nil, "a link that isn't an object reads as none")
    #expect(nodes[4].label == "plain" && nodes.count == 6, "the row itself is untouched")
  }

  @Test func missingAndDeniedDecode() throws {
    let gone = #"{"type":"nav-level","key":"x","nodes":[],"missing":true}"#
    let denied = #"{"type":"nav-level","key":"y","nodes":[],"denied":"no access"}"#
    guard case .level(let a) = try #require(NavTreeMessage(line: gone)),
      case .level(let b) = try #require(NavTreeMessage(line: denied))
    else { return }
    #expect(a.missing)
    #expect(b.denied == "no access")
  }

  @Test func aHeldLevelReplacesTheOutlinesChildren() throws {
    var store = try store()
    #expect(store.children(of: "notes").map(\.key).contains("notes/docs"))
    store.apply(try #require(NavTreeMessage(line: Self.levelLine)))
    #expect(store.children(of: "notes").map(\.key) == ["notes/.git", "terminal:s9", "notes/docs"])
    #expect(store.children(of: "unknown").isEmpty)
  }

  @Test func aMissingLevelIsForgotten() throws {
    var store = try store()
    store.apply(try #require(NavTreeMessage(line: Self.levelLine)))
    store.apply(try #require(NavTreeMessage(line: #"{"type":"nav-level","key":"notes","nodes":[],"missing":true}"#)))
    #expect(store.children(of: "notes").map(\.key).contains("notes/docs"))
  }

  @Test func aTerminalListsByTheAgentsRule() throws {
    var store = try store()
    store.apply(try #require(NavTreeMessage(line: Self.levelLine)))
    func listed(_ filter: AgentFilter, running: Bool = false, selected: Bool = false) -> Bool {
      let facts = NavFacts(
        agent: { _ in AgentFilter.Conversation(isRunning: running) },
        isSelected: { selected && $0.key == "terminal:s9" })
      return store.listedKeys(filter, facts: facts).contains("terminal:s9")
    }
    #expect(listed(.all))
    #expect(listed(.allFiles))
    #expect(!listed(.selected))
    #expect(listed(.selected, selected: true))
    #expect(!listed(.active))
    #expect(listed(.active, running: true))
  }

  @Test func theRootLevelReplacesTheRootRows() throws {
    var store = try store()
    #expect(store.children(of: ".").map(\.key) == ["apps", "notes"])
    store.apply(
      try #require(
        NavTreeMessage(
          line:
            #"{"type":"nav-level","key":".","nodes":[{"key":"file:README.md","kind":"file","label":"README.md","children":[],"path":"README.md"}]}"#
        )))
    #expect(store.children(of: ".").map(\.key) == ["file:README.md"])
    #expect(store.joined().map(\.key) == ["file:README.md"])
    let facts = NavFacts(agent: { _ in AgentFilter.Conversation(isRunning: false) })
    #expect(store.listedKeys(.allFiles, facts: facts).contains("file:README.md"))
  }

  @Test func joinedAndListedKeysTakeAHeldLevel() throws {
    var store = try store()
    store.apply(try #require(NavTreeMessage(line: Self.levelLine)))
    let notes = try #require(store.joined().first { $0.key == "notes" })
    #expect(notes.children.map(\.key) == ["notes/.git", "terminal:s9", "notes/docs"])
    let facts = NavFacts(agent: { _ in AgentFilter.Conversation(isRunning: false) })
    let keys = store.listedKeys(.allFiles, facts: facts)
    #expect(keys.contains("terminal:s9"))
    #expect(!keys.contains("file:notes/docs/plan.md"), "the outline's rows are replaced")
  }

  @Test func closingALevelFallsBackToTheOutline() throws {
    let client = HarnessClient(transport: Recording(lines: Lines()), deliver: { _ in })
    client.receive(line: Self.rootLine)
    client.receive(line: Self.notesLine)
    client.receive(line: Self.levelLine)
    #expect(client.navTree.children(of: "notes").map(\.key).contains("terminal:s9"))
    client.closeLevels(["notes"])
    #expect(client.navTree.children(of: "notes").map(\.key).contains("notes/docs"))
    #expect(!client.navTree.children(of: "notes").map(\.key).contains("terminal:s9"))
  }

  @Test func aMissingLevelIsNotOpenedAgain() {
    let lines = Lines()
    let client = HarnessClient(transport: Recording(lines: lines), deliver: { _ in })
    client.openLevels(["a"])
    client.receive(line: #"{"type":"nav-level","key":"a","nodes":[],"missing":true}"#)
    client.receive(line: Self.hello)
    #expect(lines.sent.isEmpty)
  }

  @Test func theRequestsHaveTheirWireLines() throws {
    func object(_ request: HarnessRequest) throws -> [String: Any] {
      let line = request.wireLine(req: "r1")
      return try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
    }
    let open = try object(.navOpen(keys: ["a", "b"]))
    #expect(open["type"] as? String == "nav-open")
    #expect(open["keys"] as? [String] == ["a", "b"])
    let close = try object(.navClose(keys: ["a"]))
    #expect(close["type"] as? String == "nav-close")
    let hidden = try object(.navHidden(show: true))
    #expect(hidden["type"] as? String == "nav-hidden")
    #expect(hidden["show"] as? Bool == true)
  }

  final class Lines: @unchecked Sendable {
    var sent: [String] = []
  }

  struct Recording: HarnessTransport {
    let lines: Lines
    func send(
      line: String, req: String, answer done: @escaping @Sendable (HarnessTransportAnswer) -> Void
    ) {
      lines.sent.append(line)
      done(.failed("unused"))
    }
  }

  static let hello =
    #"{"type":"hello","protocol":1,"version":"1.0.0","kinds":["agent"],"root":"/r","client":1,"features":["nav-levels"]}"#

  @Test func theOpenKeysAndTheHiddenChoiceGoAgainAfterAHello() {
    let lines = Lines()
    let client = HarnessClient(transport: Recording(lines: lines), deliver: { _ in })
    client.openLevels(["a"])
    #expect(lines.sent.isEmpty, "no hello yet: the hub's features are unknown")
    client.receive(line: Self.hello)
    #expect(lines.sent.count == 1)
    #expect(lines.sent[0].contains("nav-open"))
    client.showHidden(true)
    client.openLevels(["b"])
    client.closeLevels(["a"])
    lines.sent.removeAll()
    client.receive(line: Self.hello)
    #expect(lines.sent.count == 2)
    #expect(lines.sent[0].contains("nav-hidden"))
    #expect(lines.sent[1].contains("\"b\"") && !lines.sent[1].contains("\"a\""))
  }

  @Test func theFactsRowCarriesTheStar() {
    let row = NavFacts.conversation(
      running: true, asking: false, asleep: false, ended: false, activeElsewhere: false,
      hasMail: false, selected: false, isIdle: true, starred: true)
    #expect(row.isStarred)
    #expect(AgentFilter.active.lists(row))
  }

  @Test func theFactsRowCarriesReminders() {
    let row = NavFacts.conversation(
      running: false, asking: false, asleep: false, ended: false, activeElsewhere: false,
      hasMail: false, selected: false, hasReminders: true)
    #expect(row.hasReminders)
    let none = NavFacts.conversation(
      running: false, asking: false, asleep: false, ended: false, activeElsewhere: false,
      hasMail: false, selected: false)
    #expect(!none.hasReminders)
  }
}
