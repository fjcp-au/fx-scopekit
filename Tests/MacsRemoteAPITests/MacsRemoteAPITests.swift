import Foundation
import MacsRemoteAPI
import Testing

/// The pairing link and the transcript's shapes, which the iPhone app uses. Foundation
/// only, so these also run on Linux.
struct MacsRemoteAPITests {

  @Test func aPairingLinkRoundTrips() throws {
    let url = try #require(PairingLink.url(host: "mac.local", port: 8787, token: "abc_-1"))
    #expect(url.absoluteString == "http://mac.local:8787/?t=abc_-1")
    let link = try #require(PairingLink(string: url.absoluteString))
    #expect(link.baseURL.absoluteString == "http://mac.local:8787/")
    #expect(link.token == "abc_-1")
    #expect(link.hostName == "mac.local")
    #expect(link.url == url)
  }

  @Test func pastedLinksAreForgiving() throws {
    let link = try #require(PairingLink(string: "  HTTP://mac.local:8787/?t=tok#i=x  \n"))
    #expect(link.token == "tok")
    #expect(link.baseURL.absoluteString == "http://mac.local:8787/")
    let plain = try #require(PairingLink(string: "http://100.64.0.1:9000/state?x=1&t=tok"))
    #expect(plain.baseURL.absoluteString == "http://100.64.0.1:9000/")
    #expect(plain.token == "tok")
  }

  @Test func linksWithoutATokenOrHostAreRejected() {
    for bad in [
      "", "hello", "http://mac.local:8787/", "http://mac.local:8787/?t=", "ftp://mac/?t=x",
      "mac.local:8787/?t=x",
    ] {
      #expect(PairingLink(string: bad) == nil, "\(bad)")
    }
  }

  // MARK: Wire compatibility

  // MARK: The transcript's shapes

  @Test func aToolEntrysArgumentsCodeAsPlainJSON() throws {
    let json = """
      {"id":3,"kind":"tool","text":"a","name":"EDIT FILE","args":"a",
      "arguments":{"path":"a","n":2,"ok":true,"sha":null,"edits":[{"old_string":"x"}]}}
      """
    let entry = try JSONDecoder().decode(RemoteEntry.self, from: Data(json.utf8))
    let expected: [String: RemoteJSONValue] = [
      "path": .string("a"), "n": .number(2), "ok": .bool(true), "sha": .null,
      "edits": .array([.object(["old_string": .string("x")])]),
    ]
    #expect(entry.arguments == expected)
    let again = try JSONDecoder().decode(
      RemoteEntry.self, from: try JSONEncoder().encode(entry))
    #expect(again == entry)
  }

  @Test func anEntryWithoutArgumentsStillDecodes() throws {
    let json = #"{"id":1,"kind":"tool","text":"a","name":"READ FILE","args":"a"}"#
    let entry = try JSONDecoder().decode(RemoteEntry.self, from: Data(json.utf8))
    #expect(entry.arguments == nil)
    let encoded = String(decoding: try JSONEncoder().encode(entry), as: UTF8.self)
    #expect(!encoded.contains("arguments"), "nil is omitted, as before")
  }

  @Test func aTranscriptRoundTrips() throws {
    let transcript = RemoteTranscript(
      entries: [
        RemoteEntry(id: 0, kind: "submission", text: "go"),
        RemoteEntry(
          id: 1, kind: "tool", text: "cargo test", name: "RUN SHELL",
          args: "cargo test\ncargo clippy", attention: "stop", log: ["runs: cargo test"]),
        RemoteEntry(
          id: 2, kind: "shell", text: "ls", command: "ls", shared: true, output: "a\n", code: 0),
      ],
      gate: .approve(command: "git push", detail: "{}"), isRunning: true, activity: "approval",
      contextPercent: 12, provider: "anthropic", conversation: "c-1", micaVersion: "1.40.0")
    let decoded = try JSONDecoder().decode(
      RemoteTranscript.self, from: try JSONEncoder().encode(transcript))
    #expect(decoded == transcript)
    #expect(decoded.gate?.isApproval == true)
    #expect(!decoded.isWorking)
    #expect(decoded.entries.map(\.knownKind) == [.submission, .tool, .shell])
  }

  @Test func anUnknownEntryKindStillDecodes() throws {
    let json = """
      {"entries":[{"id":7,"kind":"hologram","text":"from the future","sparkle":true}],
      "isRunning":false}
      """
    let transcript = try JSONDecoder().decode(RemoteTranscript.self, from: Data(json.utf8))
    #expect(transcript.entries.first?.knownKind == nil)
    #expect(transcript.entries.first?.text == "from the future")
    #expect(transcript.gate == nil)
  }

  /// `earlier` was a kind (the saved screen tail) until 3.0.0: an older Mac's entry of it
  /// still decodes, as an unknown kind a view skips.
  @Test func anOldEarlierEntryDecodesAsAnUnknownKind() throws {
    let json = #"{"entries":[{"id":1,"kind":"earlier","text":"saved tail"}],"isRunning":false}"#
    let transcript = try JSONDecoder().decode(RemoteTranscript.self, from: Data(json.utf8))
    #expect(transcript.entries.count == 1)
    #expect(transcript.entries.first?.kind == "earlier")
    #expect(transcript.entries.first?.knownKind == nil)
  }
}

/// A notice's severity on the wire; how it reads is MacsShared's `NoticeStyle.isProblem`.
@Suite struct RemoteEntrySeverityTests {
  @Test func severityRidesTheEntryAndIsOptionalOnTheWire() throws {
    let entry = RemoteEntry(id: 1, kind: "notice", text: "t", voice: "harness", severity: "error")
    let decoded = try JSONDecoder().decode(RemoteEntry.self, from: JSONEncoder().encode(entry))
    #expect(decoded.severity == "error")
    let older = try JSONDecoder().decode(
      RemoteEntry.self, from: Data(#"{"id":2,"kind":"notice","text":"t"}"#.utf8))
    #expect(older.severity == nil)
  }
}
