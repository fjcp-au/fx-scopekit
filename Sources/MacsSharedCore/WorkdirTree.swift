import Foundation

/// The subdirectories a microspace's tree shows (fx-agents-arch backlog
/// `20261107023506-agents-in-subdirectories`, the user, 7 Nov): a subdirectory below a
/// microspace is shown only while a session is working in it, with the directories
/// between it and the microspace, and goes when no session is left there. A session
/// shows under the directory it is in now, so one that changes directory moves.
///
/// The one implementation of that rule: the Mac's sidebar builds its nodes with it, and
/// the phone, given the sessions' working directories (`RemoteSession.workdir`, or a
/// harness summary's `cwd`), gets the same tree by calling `nodes(workdirs:)` and
/// placing each session with `key(_:)`.
public enum WorkdirTree {
  /// A subdirectory shown under a microspace: one a session works in, or one on the way
  /// to one.
  public struct Node: Hashable, Sendable, Identifiable {
    /// Relative to the microspace root, in `WorkdirForm`'s form (never the root's `.`):
    /// the node's identity, and the key its sessions are placed by.
    public let path: String
    /// The directory's own name, its last component.
    public let name: String
    /// The subdirectories shown inside it, in name order.
    public var children: [Node]

    public var id: String { path }

    public init(path: String, name: String, children: [Node] = []) {
      self.path = path
      self.name = name
      self.children = children
    }
  }

  /// The node a session in `workdir` goes under: its working directory in `WorkdirForm`'s
  /// form, or nil for the microspace root (the root itself, unknown, or not in the form).
  public static func key(_ workdir: String?) -> String? {
    guard let form = workdir.flatMap(WorkdirForm.normalise), form != WorkdirForm.root
    else { return nil }
    return form
  }

  /// The nodes for the working directories of the microspace's live sessions (the ones
  /// with a session working in them; a session ended, or never started, is at the root),
  /// nested as on disk, each level in name order (code-point order, as the macrospace's
  /// walk). Duplicates are one node; the root and directories not in the form add none.
  public static func nodes(workdirs: some Sequence<String?>) -> [Node] {
    var paths: Set<String> = []
    for workdir in workdirs {
      guard var path = key(workdir) else { continue }
      // The directories on the way are nodes too.
      while !path.isEmpty, paths.insert(path).inserted {
        path = parent(of: path)
      }
    }
    return children(of: "", in: paths)
  }

  // MARK: The package's place

  /// The node an agent's package goes under (fx-agents-arch
  /// `docs/2026-11-27-agent-packages-design.md`: "an agent's row is at its package's place"):
  /// the folder holding `package`, a path from the microspace root (`docs/notes.md.agent`),
  /// in `key(_:)`'s form: nil for the root, and for a path not in the form.
  public static func packageFolder(of package: String) -> String? {
    guard let form = WorkdirForm.normalise(package), form != WorkdirForm.root else { return nil }
    return key(parent(of: form))
  }

  /// The folder an agent belongs to (103537, the same rule as fx-microprotocol's
  /// `locations::package_owner`): the package's folder, or that folder's parent when it is named
  /// `agents`; one level only (`agents/agents/x.agent` belongs to `agents`). Nil for the root,
  /// and for a path not in the form. `packageFolder(of:)` stays the literal folder, for finding a
  /// file beside its package.
  public static func packageOwner(of package: String) -> String? {
    guard let form = WorkdirForm.normalise(package), form != WorkdirForm.root else { return nil }
    let folder = parent(of: form)
    if folder == "agents" { return nil }
    if folder.hasSuffix("/agents") { return key(parent(of: folder)) }
    return key(folder)
  }

  // MARK: The row by state

  /// The node an agent's one row goes under (fx-agents-arch
  /// `docs/designs/2026-12-07-142505-agents-tree-windows-layouts-design.md`): its package's
  /// folder, and nowhere else, whatever its state, home or working directory. A nil result
  /// is the microspace root, as `key(_:)` has it: a package at the root, none, or one not
  /// in the form. For agents only: a shell is placed by its own directory.
  public static func place(package: String?) -> String? {
    package.flatMap(packageOwner(of:))
  }

  /// The home in `WorkdirForm`'s form (`.` for the root): the package's folder, else `home`;
  /// nil when no home is known. For `WorkingIn`.
  static func homeForm(package: String?, home: String?) -> String? {
    if let package, let form = WorkdirForm.normalise(package), form != WorkdirForm.root {
      let folder = packageOwner(of: form) ?? ""
      return folder.isEmpty ? WorkdirForm.root : folder
    }
    return home.flatMap(WorkdirForm.normalise)
  }

  /// Every node's path, the nested ones included.
  public static func paths(_ nodes: [Node]) -> [String] {
    nodes.flatMap { [$0.path] + paths($0.children) }
  }

  private static func parent(of path: String) -> String {
    guard let slash = path.lastIndex(of: "/") else { return "" }
    return String(path[..<slash])
  }

  private static func children(of parent: String, in paths: Set<String>) -> [Node] {
    paths.filter { Self.parent(of: $0) == parent }
      .sorted { $0.unicodeScalars.lexicographicallyPrecedes($1.unicodeScalars) }
      .map { path in
        Node(
          path: path, name: String(path.split(separator: "/").last ?? Substring(path)),
          children: children(of: path, in: paths))
      }
  }
}
