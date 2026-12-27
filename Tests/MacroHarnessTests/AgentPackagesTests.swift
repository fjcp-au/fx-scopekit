import Foundation
import MacroHarness
import MacsSharedCore
import Testing

/// The agent packages on the harness wire (fx-microprotocol 6.11.0, `docs/agent-packages.md`):
/// the summary's `package`, `lost`, `copy` and `clash`, and the `rescan` request with its
/// `rescanned` answer, against mitp's fixture `docs/fixtures/agent-packages.jsonl` (copied as
/// `Fixtures/agent-packages.jsonl`, kept equal to it by `AuditFixtureDriftTests`).
struct AgentPackagesTests {
  private func object(_ line: String) throws -> NSDictionary {
    try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? NSDictionary)
  }

  /// The `wire` of each fixture line whose `link` is `link`, in order, as the file's JSON.
  private func wires(_ link: String) throws -> [[String: Any]] {
    let url = try #require(
      Bundle.module.url(
        forResource: "agent-packages", withExtension: "jsonl", subdirectory: "Fixtures"))
    let text = try String(contentsOf: url, encoding: .utf8)
    return try text.split(separator: "\n").compactMap { line in
      let object = try JSONSerialization.jsonObject(with: Data(line.utf8))
      let row = try #require(object as? [String: Any])
      guard row["link"] as? String == link else { return nil }
      return row["wire"] as? [String: Any]
    }
  }

  private static let hello =
    #"{"type":"hello","protocol":1,"version":"1.140.0","kinds":["agent"],"root":"/r","client":1,"features":["restart-agent","agent-packages"]}"#
  private static let helloWithout =
    #"{"type":"hello","protocol":1,"version":"1.130.0","kinds":["agent"],"root":"/r","client":1,"features":["restart-agent"]}"#

  final class Written: @unchecked Sendable { var count = 0 }

  private func client(hello: String?, answer text: String, written: Written = Written())
    -> HarnessClient
  {
    let transport = DecideTests.Answering { req in
      written.count += 1
      return HarnessMessage(line: text.replacingOccurrences(of: "REQ", with: req)).map {
        .reply($0)
      } ?? .failed("unreadable")
    }
    let client = HarnessClient(transport: transport, deliver: { _ in })
    if let hello { client.receive(line: hello) }
    return client
  }

  // MARK: The summary

  @Test func theFixtureSummariesDecodeTheirNotices() throws {
    let summaries = try wires("summary").map(HarnessSessionSummary.init(object:))
    // the fourth line is mitp's `placed` (a fallback placement), which this decoder leaves
    // alone: the apps decode it in their own steps, so it reads as a package with no notice
    #expect(summaries.count == 5)
    #expect(summaries.map(\.starter) == Array(repeating: "felix", count: 5))
    #expect(
      summaries.map(\.package)
        == [
          "docs/notes.md.agent", "copies/engineer.agent", "old/engineer.agent",
          "tools/notes.md.agent", "docs/notes.md.agent",
        ])
    #expect(summaries.map(\.lost) == [true, false, false, false, false])
    #expect(summaries.map(\.copy) == [false, true, false, false, false])
    #expect(summaries.map(\.clash) == [false, false, true, false, false])
    #expect(summaries.map(\.packageNotice) == [.lost, .copy, .clash, nil, nil])
    #expect(summaries.map(\.about) == [nil, nil, nil, nil, "notes.md"])
  }

  @Test func anOlderHarnessSendsNoneAndAWrongOrEmptyOneIsAbsent() {
    let older = HarnessSessionSummary(object: ["cwd": "docs"])
    #expect(older.package == nil)
    #expect(!older.lost && !older.copy && !older.clash)
    #expect(older.packageNotice == nil)
    #expect(older == HarnessSessionSummary(cwd: "docs"))
    let odd = HarnessSessionSummary(
      object: ["package": "", "lost": "yes", "copy": 3, "clash": NSNull()])
    #expect(odd.package == nil)
    #expect(odd.packageNotice == nil)
    let wrong = HarnessSessionSummary(object: ["package": 4])
    #expect(wrong.package == nil)
  }

  @Test func theFieldsArePartOfEquality() {
    #expect(HarnessSessionSummary(package: "a.agent") != HarnessSessionSummary())
    #expect(HarnessSessionSummary(lost: true) != HarnessSessionSummary())
    #expect(HarnessSessionSummary(copy: true) != HarnessSessionSummary())
    #expect(HarnessSessionSummary(clash: true) != HarnessSessionSummary())
  }

  @Test func theRowSitsAtThePackagesFolderWhateverTheCwd() {
    let summary = HarnessSessionSummary(
      cwd: "src", home: "tools", package: "docs/engineer.agent")
    #expect(summary.row == "docs")
    #expect(HarnessSessionSummary(cwd: ".", package: "engineer.agent").row == nil)
    #expect(HarnessSessionSummary(cwd: "src", home: "tools").row == nil, "no package: the root")
  }

  // MARK: rescan

  @Test func rescanIsWrittenAndAnsweredAsTheFixtureShowsIt() throws {
    let up = try #require(wires("rescan").first)
    let request = HarnessRequest.rescan(location: try #require(up["location"] as? String))
    #expect(
      try object(request.wireLine(req: "r7"))
        == object(#"{"type":"rescan","location":"ms","req":"r7"}"#))
    #expect(request.session == nil, "about a microspace, not a session")
    let down = try #require(wires("rescan").dropFirst().first)
    let line = String(
      decoding: try JSONSerialization.data(withJSONObject: down, options: [.sortedKeys]),
      as: UTF8.self)
    let reply = HarnessMessage(line: line)
    #expect(reply == .rescanned(req: "r7", location: "ms", agents: 14, notices: 2))
    #expect(reply?.req == "r7")
    #expect(reply?.session == nil)
  }

  @Test func aRescannedLineMissingAFieldReadsAsUnknown() {
    #expect(
      HarnessMessage(line: #"{"type":"rescanned","req":"r","location":"ms","agents":1}"#)
        == .unknown(type: "rescanned"))
    #expect(
      HarnessMessage(line: #"{"type":"rescanned","req":"r","agents":1,"notices":0}"#)
        == .unknown(type: "rescanned"))
  }

  // MARK: The feature and the call

  @Test func theFeatureOffersTheRescan() {
    #expect(HarnessFeature.agentPackages == "agent-packages")
    #expect(client(hello: Self.hello, answer: "{}").canRescan)
    #expect(!client(hello: Self.helloWithout, answer: "{}").canRescan)
    #expect(!client(hello: nil, answer: "{}").canRescan, "before the hello")
  }

  @Test func aRescanGivesWhatItFoundOrTheHarnessWordsWhyNot() async {
    let done = client(
      hello: Self.hello,
      answer: #"{"type":"rescanned","req":"REQ","location":"ms","agents":14,"notices":2}"#)
    if case .success(let found) = await done.rescan(location: "ms") {
      #expect(found == HarnessRescan(agents: 14, notices: 2))
    } else {
      Issue.record("a rescanned answer is a success")
    }
    let refused = client(
      hello: Self.hello, answer: #"{"type":"error","req":"REQ","message":"not a microspace"}"#)
    if case .failure(let failure) = await refused.rescan(location: "x") {
      #expect(failure == HarnessCallFailure(message: "not a microspace"))
    } else {
      Issue.record("a refusal is a failure")
    }
    let odd = client(hello: Self.hello, answer: #"{"type":"pong","req":"REQ"}"#)
    if case .failure(let failure) = await odd.rescan(location: "ms") {
      #expect(failure == HarnessCallFailure(message: "unexpected answer to rescan"))
    } else {
      Issue.record("the wrong answer is a failure")
    }
  }

  @Test func aRescanIsNotSentToAHarnessThatDoesNotOfferIt() async {
    let written = Written()
    let older = client(
      hello: Self.helloWithout,
      answer: #"{"type":"rescanned","req":"REQ","location":"ms","agents":1,"notices":0}"#,
      written: written)
    if case .failure(let failure) = await older.rescan(location: "ms") {
      #expect(failure == HarnessCallFailure(message: "the hub does not offer rescan"))
    } else {
      Issue.record("an older harness fails the call")
    }
    #expect(written.count == 0, "nothing was sent")
  }

  // MARK: The package's owner (105020)

  @Test func theOwnerRuleMatchesMitpsFixtureLines() throws {
    let lines = try wires("package-owner")
    #expect(!lines.isEmpty, "the fixture has package-owner lines")
    for wire in lines {
      let package = try #require(wire["package"] as? String)
      let owner = try #require(wire["owner"] as? String)
      #expect(
        WorkdirTree.packageOwner(of: package) == (owner == "." ? nil : owner),
        "owner of \(package)")
    }
  }
}
