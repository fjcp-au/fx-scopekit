#if os(macOS)
import Foundation

/// Where the drift suites find a fixture's owner, and which versions of it they accept.
///
/// - The owner is found by walking up from the calling test file to the nearest directory
///   that holds the owner's path (so the suite's layout under `fx-agents/` can change).
/// - A copy is green when it equals the owner's latest release tag (`git tag`, highest
///   version) or the owner's `main`; it is red only when it equals neither. An owner's edit
///   in its working copy, or on a branch not yet merged, never turns it red.
/// - An owner with no tag is compared on `main` alone; with no `main` (or no git) the
///   working copy is read, as before.
/// - An owner that can't be found is a failure, not a skip.
/// - A copy taken from an owner's feature branch stays red until that branch is on `main`.
public struct FixtureOwner {
  public struct Missing: Error, CustomStringConvertible {
    public let relative: String
    public var description: String {
      "\(relative) not found above this repo: is the fx-agents suite checked out?"
    }
  }

  /// The owner's repo directory (`fx-microprotocol`, say).
  public let repo: URL
  /// The owner's path inside the repo, as in `docs/protocol-catalog.jsonl`.
  public let path: String
  /// The versions accepted, newest first: a tag name, `main`; empty means the working copy.
  public let refs: [String]

  public init(_ relative: String, from file: String = #filePath) throws {
    var dir = URL(fileURLWithPath: file).deletingLastPathComponent()
    while dir.path != "/" {
      let parts = relative.split(separator: "/", maxSplits: 1).map(String.init)
      // the owner's repo folder is enough: its file may be deleted or renamed mid-edit, and
      // the tag and `main` still have it
      if FileManager.default.fileExists(atPath: dir.appendingPathComponent(parts[0]).path) {
        self.init(repo: dir.appendingPathComponent(parts[0]), path: parts.count > 1 ? parts[1] : "")
        return
      }
      dir.deleteLastPathComponent()
    }
    throw Missing(relative: relative)
  }

  public init(repo: URL, path: String) {
    self.repo = repo
    self.path = path
    var found: [String] = []
    if let tags = Self.git(repo, ["tag", "--sort=-v:refname"]),
      let latest = String(decoding: tags, as: UTF8.self)
        .split(separator: "\n").first(where: { $0.hasPrefix("v") })
    {
      found.append(String(latest))
    }
    if Self.git(repo, ["rev-parse", "--verify", "--quiet", "main"]) != nil {
      found.append("main")
    }
    refs = found
  }

  private func file(_ sub: String) -> String {
    [path, sub].filter { !$0.isEmpty }.joined(separator: "/")
  }

  /// The owner's bytes at `ref` (nil: the working copy) for `sub` inside the owner's path.
  public func data(at ref: String?, _ sub: String = "") -> Data? {
    guard let ref else {
      return try? Data(contentsOf: repo.appendingPathComponent(file(sub)))
    }
    return Self.git(repo, ["show", "\(ref):\(file(sub))"])
  }

  /// The file names directly under the owner's path at `ref` (nil: the working copy).
  public func names(at ref: String?) -> [String]? {
    if let ref {
      guard let out = Self.git(repo, ["ls-tree", "--name-only", "\(ref):\(path)"]) else {
        return nil
      }
      return String(decoding: out, as: UTF8.self).split(separator: "\n").map(String.init).sorted()
    }
    return try? FileManager.default.contentsOfDirectory(
      atPath: repo.appendingPathComponent(path).path
    ).sorted()
  }

  /// The versions to compare with: the accepted refs, or the working copy when there are none.
  private var versions: [String?] { refs.isEmpty ? [nil] : refs.map { Optional($0) } }

  /// True when `copy` equals the owner's file (`sub` inside its path) at an accepted version.
  public func accepts(_ copy: Data, _ sub: String = "") -> Bool {
    versions.contains { data(at: $0, sub) == copy }
  }

  /// What differs between the copy's files (`copy` reads one by name) and the owner's `.jsonl`
  /// files: empty when the copy equals the owner at an accepted version, else the problems
  /// against the newest accepted version, one line per file.
  /// `ignoring` names files of the owner's that the copy doesn't keep.
  public func directoryProblems(
    _ copyNames: [String], ignoring: Set<String> = [], copy: (String) -> Data?
  ) -> [String] {
    var newest: [String]?
    for ref in versions {
      let owned = (names(at: ref) ?? []).filter { $0.hasSuffix(".jsonl") && !ignoring.contains($0) }
      var problems: [String] = []
      problems += copyNames.filter { !owned.contains($0) }.map { "\($0): not in the owner" }
      problems += owned.filter { !copyNames.contains($0) }.map { "\($0): missing from the copy" }
      problems += owned.filter { copyNames.contains($0) && data(at: ref, $0) != copy($0) }
        .map { "\($0): differs" }
      if problems.isEmpty { return [] }
      newest = newest ?? problems
    }
    return newest ?? []
  }

  /// What a failure says: the owner, the versions compared and what to recopy.
  public func message(_ copies: String) -> String {
    let compared = refs.isEmpty ? "its working copy" : refs.joined(separator: " and ")
    return "\(copies) matches neither \(repo.lastPathComponent)'s \(compared) "
      + "(\(path.isEmpty ? "." : path)): recopy it from the owner's latest release or main"
  }

  private static func git(_ repo: URL, _ arguments: [String]) -> Data? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    process.arguments = ["-C", repo.path] + arguments
    // never climb out of the owner's folder to some other repo above it
    process.environment = ProcessInfo.processInfo.environment.merging([
      "GIT_CEILING_DIRECTORIES": repo.deletingLastPathComponent().path
    ]) { _, new in new }
    let out = Pipe()
    process.standardOutput = out
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return nil }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return process.terminationStatus == 0 ? data : nil
  }
}
#endif
