#if os(macOS)
import FixtureOwner
import Foundation
import Testing

/// `FixtureOwner` on a throwaway git repo made in the test: which versions of the owner a
/// copy may equal.
struct FixtureOwnerTests {
  private func git(_ repo: URL, _ arguments: String...) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    process.arguments =
      ["-C", repo.path, "-c", "user.name=t", "-c", "user.email=t@localhost",
       "-c", "commit.gpgsign=false"] + arguments
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    try #require(process.terminationStatus == 0)
  }

  private func write(_ repo: URL, _ text: String) throws {
    try Data(text.utf8).write(to: repo.appendingPathComponent("f.jsonl"))
  }

  /// A repo with `f.jsonl` as "one" tagged `tag` (when given), then "two" on `main`, then
  /// "three" in the working copy.
  private func makeRepo(tag: String?) throws -> FixtureOwner {
    let repo = FileManager.default.temporaryDirectory
      .appendingPathComponent("fixture-owner-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    try git(repo, "init", "-q", "-b", "main")
    try write(repo, "one")
    try git(repo, "add", "f.jsonl")
    try git(repo, "commit", "-q", "-m", "one")
    if let tag { try git(repo, "tag", tag) }
    try write(repo, "two")
    try git(repo, "commit", "-q", "-am", "two")
    try write(repo, "three")
    return FixtureOwner(repo: repo, path: "f.jsonl")
  }

  @Test func theLatestTagIsGreen() throws {
    let owner = try makeRepo(tag: "v1.0.0")
    #expect(owner.refs == ["v1.0.0", "main"])
    #expect(owner.accepts(Data("one".utf8)))
  }

  @Test func mainIsGreen() throws {
    #expect(try makeRepo(tag: "v1.0.0").accepts(Data("two".utf8)))
  }

  @Test func theWorkingCopyAloneIsRed() throws {
    let owner = try makeRepo(tag: "v1.0.0")
    #expect(!owner.accepts(Data("three".utf8)))
    #expect(owner.message("Fixtures/f.jsonl").contains("v1.0.0 and main"))
  }

  @Test func withNoTagMainAloneCounts() throws {
    let owner = try makeRepo(tag: nil)
    #expect(owner.refs == ["main"])
    #expect(!owner.accepts(Data("one".utf8)))
    #expect(owner.accepts(Data("two".utf8)))
  }

  @Test func aDirectoryFailureNamesTheFiles() throws {
    let owner = try makeRepo(tag: "v1.0.0")
    // the owner has f.jsonl ("one" at the tag, "two" on main); the copy has a different
    // f.jsonl and a file the owner lacks
    let problems = FixtureOwner(repo: owner.repo, path: "").directoryProblems(
      ["f.jsonl", "extra.jsonl"],
      copy: { $0 == "f.jsonl" ? Data("zzz".utf8) : Data() })
    #expect(problems.contains("f.jsonl: differs"))
    #expect(problems.contains("extra.jsonl: not in the owner"))
    #expect(
      FixtureOwner(repo: owner.repo, path: "").directoryProblems(
        ["f.jsonl"], copy: { _ in Data("two".utf8) }
      ).isEmpty)
  }

  @Test func theOwnersFileMayBeGoneFromItsWorkingCopy() throws {
    let owner = try makeRepo(tag: "v1.0.0")
    try FileManager.default.removeItem(at: owner.repo.appendingPathComponent("f.jsonl"))
    let found = try FixtureOwner(
      "\(owner.repo.lastPathComponent)/f.jsonl",
      from: owner.repo.deletingLastPathComponent().appendingPathComponent("x.swift").path)
    #expect(found.accepts(Data("two".utf8)))
  }

  @Test func withNoGitTheWorkingCopyCounts() throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("fixture-owner-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try write(dir, "three")
    let owner = FixtureOwner(repo: dir, path: "f.jsonl")
    #expect(owner.refs.isEmpty)
    #expect(owner.accepts(Data("three".utf8)))
  }
}
#endif
