import Foundation
import MacsSharedCore

// The navigation tree (maha `docs/protocol.md`, "Navigation tree"): the sidebar's rows, as
// the harness builds them. Two broadcasts, once `hello` names `nav-tree`: `nav-root` (the
// folders down to each microspace) and `nav-microspace` (one microspace's rows). They are
// decoded here beside `HarnessMessage`, so a new message needs no new case (and no major
// bump): hand each raw line to `NavTreeMessage(line:)`. With the `nav-levels` feature a third
// message, `nav-level`, gives one row's children, whole and in order, to a client that opened
// the row (`HarnessClient.openLevels(_:)`); fx-agents-arch `docs/2026-12-04-tree-on-expand-design.md`.

/// What a node is. A kind this build doesn't know (a newer harness's) is not decoded: the
/// node is skipped with its children and the rest of the tree is read.
public enum NavKind: Equatable, Hashable, Sendable {
  case folder, microspace, directory, agent, file, shell, reminder
  /// A terminal session, keyed `terminal:<session>` (`nav-levels`' harness).
  case terminal

  public init?(wire: String) {
    switch wire {
    case "folder": self = .folder
    case "microspace": self = .microspace
    case "directory": self = .directory
    case "agent": self = .agent
    case "file": self = .file
    case "shell": self = .shell
    case "reminder": self = .reminder
    case "terminal": self = .terminal
    default: return nil
    }
  }
}

/// Where a file row's symbolic link or Finder alias leads (maha's `link`, on a `file` node
/// only when it is one; fx-agents-arch `docs/2026-12-05-link-arrow-design.md`). Only the
/// macrospace is looked at: an original outside it is named by `to` alone.
public struct NavLink: Equatable, Hashable, Sendable {
  /// The original's absolute path, as far as maha could tell; nil when an alias holds none.
  /// It comes from the disk: show it through `UntrustedText`.
  public var to: String?
  /// The original's own row's key, when it is inside the macrospace and on disk; opaque.
  public var key: String?
  /// The original is inside the macrospace and a folder (sent only when true).
  public var folder: Bool
  /// The original should be inside the macrospace but isn't there (sent only when true).
  public var gone: Bool

  public init(to: String? = nil, key: String? = nil, folder: Bool = false, gone: Bool = false) {
    self.to = to
    self.key = key
    self.folder = folder
    self.gone = gone
  }

  init(object: [String: Any]) {
    self.init(
      to: object["to"] as? String, key: object["key"] as? String,
      folder: (object["folder"] as? Bool) ?? false, gone: (object["gone"] as? Bool) ?? false)
  }
}

/// One row of the tree, with its rows below it.
public struct NavNode: Equatable, Hashable, Sendable, Identifiable {
  /// A stable key, unique across the macrospace: a path from the macrospace root for a
  /// folder, microspace or directory; `agent:<ms>|<id>`, `file:<path>`, `shell:<ms>|<id>/<name>`,
  /// `reminder:<ms>|<prompt id>` or `terminal:<session>` (`<ms>` is the microspace's own key).
  /// Opaque: an app never parses one.
  public var key: String
  public var kind: NavKind
  /// What the row is called. Names come from the disk or an agent: show them through
  /// `UntrustedText`.
  public var label: String
  public var children: [NavNode]
  /// A microspace leaf of `nav-root`: its location.
  public var location: String?
  /// An agent's id (its start stamp and name), or a reminder's prompt id.
  public var id: String?
  /// The session that runs it, when one does.
  public var session: String?
  /// A file's path inside its microspace.
  public var path: String?
  /// It is gone (sent only when true).
  public var gone: Bool
  /// A shell's name.
  public var shell: String?
  /// A dot file, a git-ignored path, or anything under an ignored folder (sent only to a
  /// client that asked to show hidden files, `showHidden(_:)`; sent only when true).
  public var hidden: Bool
  /// A file row that is a symbolic link or a Finder alias: where it leads. Nil for any other
  /// row, and from a harness that sends none.
  public var link: NavLink?

  public init(
    key: String, kind: NavKind, label: String, children: [NavNode] = [], location: String? = nil,
    id: String? = nil, session: String? = nil, path: String? = nil, gone: Bool = false,
    shell: String? = nil, hidden: Bool = false, link: NavLink? = nil
  ) {
    self.link = link
    self.key = key
    self.kind = kind
    self.label = label
    self.children = children
    self.location = location
    self.id = id
    self.session = session
    self.path = path
    self.gone = gone
    self.shell = shell
    self.hidden = hidden
  }

  /// A node from its JSON object; nil without a key, a known kind and a label (always sent).
  /// A child that lacks them, or has a kind unknown here, is skipped with its children, so one
  /// bad row costs only itself.
  init?(object: [String: Any]) {
    guard let key = object["key"] as? String,
      let kind = (object["kind"] as? String).flatMap(NavKind.init(wire:)),
      let label = object["label"] as? String
    else { return nil }
    func text(_ name: String) -> String? { object[name] as? String }
    self.init(
      key: key, kind: kind, label: label,
      children: NavNode.nodes(object["children"]), location: text("location"),
      id: text("id"), session: text("session"), path: text("path"),
      gone: (object["gone"] as? Bool) ?? false, shell: text("shell"),
      hidden: (object["hidden"] as? Bool) ?? false,
      link: (object["link"] as? [String: Any]).map(NavLink.init(object:)))
  }

  static func nodes(_ value: Any?) -> [NavNode] {
    ((value as? [Any]) ?? []).compactMap { ($0 as? [String: Any]).flatMap(NavNode.init(object:)) }
  }

  /// Every node below this one, depth first, this one first.
  public var descendants: [NavNode] { [self] + children.flatMap(\.descendants) }
}

/// One row's children (`nav-level`): whole, in order, every kind together by label.
public struct NavLevel: Equatable, Sendable {
  /// The row's key: the root `.`, a folder, a microspace or a directory.
  public var key: String
  public var nodes: [NavNode]
  /// The row is gone: `nodes` is empty and the app forgets the row's level.
  public var missing: Bool
  /// macOS refused the folder: the row shows greyed with this reason.
  public var denied: String?
  /// How many rows past the 100 were left out (0 when none).
  public var more: Int

  public init(
    key: String, nodes: [NavNode] = [], missing: Bool = false, denied: String? = nil, more: Int = 0
  ) {
    self.key = key
    self.nodes = nodes
    self.missing = missing
    self.denied = denied
    self.more = more
  }
}

/// A `nav-root`, `nav-microspace` or `nav-level` line.
public enum NavTreeMessage: Equatable, Sendable {
  /// The folders down to each microspace; each microspace is a leaf naming its `location`.
  case root(nodes: [NavNode])
  /// One microspace's rows, in order.
  case microspace(location: String, nodes: [NavNode])
  /// One row's children, for a client that opened it.
  case level(NavLevel)

  /// The message a line holds; nil for any other line, or one without its fields.
  public init?(line: String) {
    guard let data = line.data(using: .utf8),
      let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      let type = object["type"] as? String
    else { return nil }
    switch type {
    case "nav-root":
      guard let nodes = object["nodes"] as? [Any] else { return nil }
      self = .root(nodes: NavNode.nodes(nodes))
    case "nav-microspace":
      guard let location = object["location"] as? String, let nodes = object["nodes"] as? [Any]
      else { return nil }
      self = .microspace(location: location, nodes: NavNode.nodes(nodes))
    case "nav-level":
      guard let key = object["key"] as? String, let nodes = object["nodes"] as? [Any] else {
        return nil
      }
      self = .level(
        NavLevel(
          key: key, nodes: NavNode.nodes(nodes), missing: (object["missing"] as? Bool) ?? false,
          denied: object["denied"] as? String, more: (object["more"] as? Int) ?? 0))
    default: return nil
    }
  }
}

/// The tree as the app holds it: the latest `nav-root` and each microspace's rows, and the
/// levels the app opened (`nav-level`), by key.
public struct NavTreeStore: Equatable, Sendable {
  public private(set) var root: [NavNode] = []
  public private(set) var microspaces: [String: [NavNode]] = [:]
  /// The levels held, by the opened row's key. A held level is the row's children, in place of
  /// the outline's.
  public private(set) var levels: [String: NavLevel] = [:]
  /// Goes up on every message applied, so a view can tell.
  public private(set) var version = 0

  public init() {}

  /// Takes a message. A `nav-root` drops the rows of a microspace it no longer lists; a
  /// `nav-microspace` for one it doesn't list is kept until the next `nav-root`.
  public mutating func apply(_ message: NavTreeMessage) {
    switch message {
    case .root(let nodes):
      root = nodes
      let kept = Set(
        root.flatMap(\.descendants).compactMap { $0.kind == .microspace ? $0.location : nil })
      microspaces = microspaces.filter { kept.contains($0.key) }
    case .microspace(let location, let nodes):
      microspaces[location] = nodes
    case .level(let level):
      if level.missing {
        levels.removeValue(forKey: level.key)
      } else {
        levels[level.key] = level
      }
    }
    version += 1
  }

  /// Forgets the levels of closed rows (the app sent `nav-close`).
  public mutating func forgetLevels(_ keys: some Sequence<String>) {
    for key in keys { levels.removeValue(forKey: key) }
    version += 1
  }

  /// The rows below the row `key`: its level when one is held, else what the outline has
  /// there (empty for an unknown key).
  /// The root `.` is a row too: its level when held, else the outline's rows.
  public func children(of key: String) -> [NavNode] {
    let rows: [NavNode]
    if key == "." {
      rows = levels["."]?.nodes ?? root
    } else if let found = find(key, in: levels["."]?.nodes ?? root) {
      rows = below(found)
    } else {
      return []
    }
    return rows.map(joined(_:))
  }

  /// The rows below a node as the tree shows them: its level, a microspace's own rows, or
  /// the outline's children.
  private func below(_ node: NavNode) -> [NavNode] {
    if let level = levels[node.key] { return level.nodes }
    if node.kind == .microspace, let location = node.location, let rows = microspaces[location] {
      return rows
    }
    return node.children
  }

  private func find(_ key: String, in nodes: [NavNode]) -> NavNode? {
    for node in nodes {
      if node.key == key { return node }
      if let hit = find(key, in: below(node)) { return hit }
    }
    return nil
  }

  /// The tree is empty (no `nav-root` yet, or an empty one).
  public var isEmpty: Bool { root.isEmpty }

  /// A node's rows with each microspace leaf's own rows below it, in the order sent.
  public func joined() -> [NavNode] { (levels["."]?.nodes ?? root).map(joined(_:)) }

  private func joined(_ node: NavNode) -> NavNode {
    var node = node
    if let level = levels[node.key] {
      node.children = level.nodes.map(joined(_:))
    } else if node.kind == .microspace, let location = node.location, let rows = microspaces[location] {
      node.children = rows
    } else {
      node.children = node.children.map(joined(_:))
    }
    return node
  }
}

/// What the filter needs of each node, from the app.
/// Not `Sendable` on purpose: a per-pass value holding the app's closures.
public struct NavFacts {
  /// An agent node's facts: running, asking and asleep from the session's summary; ended,
  /// active elsewhere and mail from the `conversations` listing by `id`; selected from the app.
  /// Asked for a `terminal` node too, which lists by this rule (the app answers by its `session`).
  public var agent: (NavNode) -> AgentFilter.Conversation
  /// A shell node is busy or running now.
  public var isActive: (NavNode) -> Bool
  /// A node is the selected row (any kind).
  public var isSelected: (NavNode) -> Bool
  /// A microspace (by location) has a scheduled prompt.
  public var hasSchedule: (String) -> Bool
  /// A node is hidden (a dot-folder, or git-ignored).
  public var isHidden: (NavNode) -> Bool
  /// A shell or worker node is red itself (Attention lists such a child, 083816).
  public var isWaitingOnYou: (NavNode) -> Bool

  public init(
    agent: @escaping (NavNode) -> AgentFilter.Conversation,
    isActive: @escaping (NavNode) -> Bool = { _ in false },
    isSelected: @escaping (NavNode) -> Bool = { _ in false },
    hasSchedule: @escaping (String) -> Bool = { _ in false },
    isHidden: @escaping (NavNode) -> Bool = { _ in false },
    isWaitingOnYou: @escaping (NavNode) -> Bool = { _ in false }
  ) {
    self.isWaitingOnYou = isWaitingOnYou
    self.agent = agent
    self.isActive = isActive
    self.isSelected = isSelected
    self.hasSchedule = hasSchedule
    self.isHidden = isHidden
  }

  /// An agent node's facts from a listing entry (nil for one not listed): ended is
  /// `ended`, active elsewhere and mail as the listing says; running, asking and asleep
  /// come from the summary, `selected` from the app, `hasReminders` from the app's
  /// scheduled prompts (default false).
  public static func conversation(
    running: Bool, asking: Bool, asleep: Bool, ended: Bool, activeElsewhere: Bool, hasMail: Bool,
    selected: Bool, hasRunningShell: Bool = false, isIdle: Bool = false,
    waitingOnYou: Bool = false, starred: Bool = false, hasReminders: Bool = false
  ) -> AgentFilter.Conversation {
    AgentFilter.Conversation(
      isRunning: running, hasEnded: ended, isActiveElsewhere: activeElsewhere, hasMail: hasMail,
      isSelected: selected, isPaused: asleep, isAsking: asking, hasReminders: hasReminders,
      hasRunningShell: hasRunningShell, isIdle: isIdle, waitingOnYou: waitingOnYou,
      isStarred: starred)
  }

  /// An inactive conversation's state (isos-2): the listing's `status` (maha's, which puts
  /// Failed before a stop), else the fallback from what the app knows: held by a MICA outside
  /// this window wins; then a listed stop, a pending one included, as `isStopped` reads it,
  /// Held (has mail) with mail waiting; otherwise Inactive. Moved here from isos's
  /// `HarnessRowText` so both apps read one rule (082750).
  public static func inactiveState(_ conversation: HarnessConversation) -> AgentStatus {
    if let status = conversation.status { return status }
    if conversation.activeElsewhere { return .activeElsewhere }
    guard isStopped(conversation.stop) else { return .inactive }
    return (conversation.mail ?? 0) > 0 ? .stoppedHasMail : .stopped
  }

  /// A listed stop that shows as Held on an inactive row (item 112312): one that has taken,
  /// or one still pending. A state this build doesn't know reads as no stop.
  public static func isStopped(_ stop: AgentStop?) -> Bool {
    switch stop?.state {
    case .stopped, .pending: true
    case .other, nil: false
    }
  }

  /// The facts of an agent with no running session, from its listing entry: one function for
  /// both apps, so a failed agent with no session is red in both (082750); a held one is not (082039).
  public static func inactive(
    _ conversation: HarnessConversation, selected: Bool, hasReminders: Bool
  ) -> AgentFilter.Conversation {
    AgentFilter.Conversation(
      isRunning: false, hasEnded: false, isActiveElsewhere: conversation.activeElsewhere,
      hasMail: (conversation.mail ?? 0) > 0, isSelected: selected, isPaused: false,
      isAsking: false, hasReminders: hasReminders, hasRunningShell: false, isIdle: false,
      waitingOnYou: inactiveState(conversation).waitingOnYou, isStarred: conversation.isStarred)
  }
}

extension NavTreeStore {
  /// The keys of the rows `filter` lists, worked out in one pass over the joined tree. An
  /// agent lists by its facts; a shell (or a kind this build doesn't know) with its listed
  /// agent by `listsChild`; a reminder with its listed agent; a file by `listsFile`; a folder,
  /// microspace or directory by what it holds. A selected row of any kind lists, with its
  /// ancestors.
  /// `showsIdle` (default false) lists idle agents under Active too (003050).
  public func listedKeys(
    _ filter: AgentFilter, facts: NavFacts, showsHidden: Bool = false, showsIdle: Bool = false
  ) -> Set<String> {
    var keys = Set<String>()
    for node in joined() {
      _ = list(node, filter, facts, showsHidden, showsIdle, parentListed: false, into: &keys)
    }
    return keys
  }

  /// What is listed at or below a node, for the rows above it.
  private struct Held {
    /// A listed agent.
    var agent = false
    /// A listed file, or a selected row of any other kind.
    var file = false
    /// A microspace.
    var microspace = false
    /// A microspace with a scheduled prompt.
    var scheduled = false

    mutating func add(_ other: Held) {
      agent = agent || other.agent
      file = file || other.file
      microspace = microspace || other.microspace
      scheduled = scheduled || other.scheduled
    }
  }

  /// Lists `node` and what is below it into `keys`; says what it holds.
  private func list(
    _ node: NavNode, _ filter: AgentFilter, _ facts: NavFacts, _ showsHidden: Bool,
    _ showsIdle: Bool, parentListed: Bool, into keys: inout Set<String>
  ) -> Held {
    var below = Held()
    switch node.kind {
    case .agent:
      // A shell beneath it that is busy lists the agent too, like a reminder (042144).
      var conversation = facts.agent(node)
      if node.children.contains(where: { $0.kind == .shell && facts.isActive($0) }) {
        conversation.hasRunningShell = true
      }
      let listed = filter.lists(conversation, showsIdle: showsIdle)
      for child in node.children {
        below.add(
          list(child, filter, facts, showsHidden, showsIdle, parentListed: listed, into: &keys))
      }
      if listed || below.file { keys.insert(node.key) }
      return Held(agent: listed || below.file)
    case .terminal:
      // A terminal goes through the agents' rule, as macs's own terminal rows do.
      let listed = facts.isSelected(node) || filter.lists(facts.agent(node), showsIdle: showsIdle)
      if listed { keys.insert(node.key) }
      return Held(agent: listed)
    case .shell, .reminder:
      let selected = facts.isSelected(node)
      let shown = parentListed
        && ((node.kind == .reminder && filter >= .active) || filter.listsChild(
            isActive: facts.isActive(node), waitingOnYou: facts.isWaitingOnYou(node)))
      if shown || selected { keys.insert(node.key) }
      return Held(file: selected)
    case .file:
      let listed = filter.listsFile(
        isSelected: facts.isSelected(node), isHidden: facts.isHidden(node), showsHidden: showsHidden)
      for child in node.children {
        below.add(
          list(child, filter, facts, showsHidden, showsIdle, parentListed: false, into: &keys))
      }
      if listed || below.agent { keys.insert(node.key) }
      return Held(agent: below.agent, file: listed)
    case .folder, .microspace, .directory:
      let isMicrospace = node.kind == .microspace
      let scheduled = isMicrospace && (node.location.map(facts.hasSchedule) ?? false)
      for child in node.children {
        below.add(
          list(child, filter, facts, showsHidden, showsIdle, parentListed: false, into: &keys))
      }
      let selected = facts.isSelected(node)
      let listed =
        selected
        || filter.listsContainer(
          holdingListed: below.agent, holdingMicrospace: below.microspace, isMicrospace: isMicrospace,
          hasSchedule: scheduled || below.scheduled, holdingListedFile: below.file,
          isHidden: facts.isHidden(node), showsHidden: showsHidden)
      if listed { keys.insert(node.key) }
      return Held(
        agent: below.agent, file: below.file || selected, microspace: below.microspace || isMicrospace,
        scheduled: below.scheduled || scheduled)
    }
  }
}
