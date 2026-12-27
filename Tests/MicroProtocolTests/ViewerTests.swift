import Foundation
import Testing

@testable import MicroProtocol

/// The viewer protocol against its owner's fixture (`Fixtures/v2/viewer.jsonl`, a copy of
/// fx-microprotocol's `docs/fixtures/viewer.jsonl`; `FixtureDriftTests` keeps it in step):
/// one conversation between a front end and a view-file process, each line
/// `{"dir": "down" | "up", "wire"}`.
struct ViewerTests {
  static func lines() throws -> [(isDown: Bool, wire: [String: Any])] {
    let text = try String(contentsOf: WireTests.fixture("v2/viewer.jsonl"), encoding: .utf8)
    return try text.split(separator: "\n").map { line in
      let object = try #require(
        try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
      return (object["dir"] as? String == "down", try #require(object["wire"] as? [String: Any]))
    }
  }

  static func down() throws -> [ViewerEvent] {
    try lines().filter(\.isDown).map { try #require(ViewerEvent(object: $0.wire)) }
  }

  @Test func everyDownFrameDecodes() throws {
    let events = try Self.down()
    #expect(!events.isEmpty)
    for event in events {
      if case .unknown(let type) = event { Issue.record("not decoded: \(type)") }
    }
  }

  @Test func theStates() throws {
    let events = try Self.down()
    #expect(events.first == .state(.ok))
    #expect(events.contains(.state(.ok, tag: "c2")), "a refresh's answer echoes its tag")
    #expect(events.contains(.state(.missing, detail: ViewerDetail(message: "File removed"))))
    #expect(
      events.contains(
        .state(
          .refused,
          detail: ViewerDetail(
            message: "the sandbox rules refuse this file", rule: "deny read ~/.ssh/**"))))
    #expect(
      events.contains(
        .state(
          .tooLarge,
          detail: ViewerDetail(
            message: "61.3 MB is over the 50 MiB cap", size: 61_300_000, cap: 52_428_800))))
    #expect(events.contains(.state(.error, detail: ViewerDetail(message: "Is a directory"))))
  }

  @Test func theContent() throws {
    let chunks = try Self.down().compactMap { event -> ViewerContentChunk? in
      if case .content(let chunk) = event { chunk } else { nil }
    }
    let first = try #require(chunks.first)
    #expect(first.seq == 1)
    #expect(first.path == "docs/technical-design.md")
    #expect(first.mediaType == Viewer.markdown)
    #expect(first.size == 43)
    #expect(first.sha256 == "ddab3b488f43a1a27845460568e2acf2799f420fef0d0afe7890b5afc08c06e7")
    #expect(first.modified == "2026-11-10T21:14:02+11:00")
    #expect((first.chunk, first.chunks) == (0, 1))
    #expect(
      String(decoding: first.data, as: UTF8.self)
        == "# Design\n\n![concepts](images/concepts.svg)\n")
    #expect(first.data.count == first.size)
    #expect(first.tag == nil)
    #expect(chunks.map(\.seq) == [1, 2, 2])
    #expect(chunks.last?.tag == "c2", "the refresh's resend, under the same seq")
  }

  @Test func theResources() throws {
    let events = try Self.down()
    #expect(
      events.contains(
        .resource(
          ViewerResourceChunk(
            id: "r1", path: "images/concepts.svg", mediaType: Viewer.svg,
            data: Data("<svg xmlns=\"http://www.w3.org/2000/svg\"/>\n".utf8)))))
    #expect(
      events.contains(
        .resourceFailed(
          id: "r2", reason: .refused, detail: ViewerDetail(message: "outside the microspace"),
          tag: "c2")))
    #expect(events.contains(.resourceFailed(id: "r3", reason: .missing)))
    // A resource over one chunk: `chunk` is omitted when 0, `chunks` when 1.
    let big = events.compactMap { event -> ViewerResourceChunk? in
      if case .resource(let chunk) = event, chunk.id == "r4" { chunk } else { nil }
    }
    #expect(big.map(\.chunk) == [0, 1])
    #expect(big.map(\.chunks) == [2, 2])
  }

  /// The fixture's up frames are exactly what this build writes.
  @Test func everyUpFrameIsOneWeWrite() throws {
    let up = try Self.lines().filter { !$0.isDown }.map(\.wire)
    let ours: [ViewerInput] = [
      .resourceRequest(id: "r1", path: "images/concepts.svg"),
      .resourceRequest(id: "r2", path: "../../../.ssh/id_ed25519", tag: "c2"),
      .resourceRequest(id: "r3", path: "images/gone.png"),
      .resourceRequest(id: "r4", path: "images/big.png"),
      .refresh(tag: "c2"), .refresh(),
      .linkRequest(id: "w1", target: "z/AAA.md", tag: "c2"),
      .linkRequest(id: "w2", target: "AAA.md"),
      .linkRequest(id: "w3", target: "nowhere.md"),
    ]
    #expect(up.count == ours.count)
    for (wire, input) in zip(up, ours) {
      let written = try #require(
        try JSONSerialization.jsonObject(with: Data(input.wireLine.utf8)) as? [String: Any])
      #expect(NSDictionary(dictionary: written).isEqual(to: wire), "\(input)")
    }
  }

  @Test func theStartPayload() throws {
    let payload = Viewer.startPayload(path: "docs/images/concepts.svg")
    #expect(payload == #"{"path":"docs/images/concepts.svg"}"#)
  }

  /// The whole fixture through the assembly: each reading and each resource, whole.
  @Test func theFixtureAssembles() throws {
    var assembly = ViewerAssembly()
    var files: [ViewerFile] = []
    var resources: [ViewerResource] = []
    for event in try Self.down() {
      switch event {
      case .content(let chunk): if let file = assembly.take(chunk) { files.append(file) }
      case .resource(let chunk):
        if let resource = assembly.take(chunk) { resources.append(resource) }
      default: break
      }
    }
    #expect(files.map(\.seq) == [1, 2, 2])
    #expect(files.last?.data == Data("# Design\n".utf8))
    #expect(files.last?.format == .markdown)
    #expect(files.last?.name == "technical-design.md")
    #expect(resources.map(\.path) == ["images/concepts.svg", "images/big.png"])
    let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data([0, 0, 0])
    #expect(resources.last?.data == png, "two chunks, joined in order")
  }

  // MARK: Reading leniently

  @Test func aFrameThisBuildDoesntKnowIsUnknown() {
    #expect(ViewerEvent(line: #"{"type":"viewer-later","x":1}"#) == .unknown(type: "viewer-later"))
    #expect(
      ViewerEvent(line: #"{"type":"viewer-content","seq":1}"#) == .unknown(type: "viewer-content"))
    #expect(ViewerEvent(line: "not json") == nil)
    #expect(ViewerEvent(line: #"{"state":"ok"}"#) == nil)
  }

  @Test func aStateNewerThanThisBuildReadsAsError() {
    #expect(
      ViewerEvent(
        line: #"{"type":"viewer-state","state":"asleep","detail":{"message":"zzz","later":1}}"#)
        == .state(.error, detail: ViewerDetail(message: "zzz")))
    #expect(
      ViewerEvent(line: #"{"type":"viewer-resource-failed","id":"r1","reason":"ok"}"#)
        == .resourceFailed(id: "r1", reason: .error), "a failure is never ok")
  }

  @Test func chunkCounts() {
    #expect(Viewer.chunkCount(size: 0) == 1)
    #expect(Viewer.chunkCount(size: 1) == 1)
    #expect(Viewer.chunkCount(size: Viewer.chunkBytes) == 1)
    #expect(Viewer.chunkCount(size: Viewer.chunkBytes + 1) == 2)
    #expect(Viewer.chunkCount(size: Viewer.sizeCapBytes) == 50)
  }

  @Test func formatsByMediaTypeAndByName() {
    #expect(ViewerFormat(mediaType: "application/pdf") == .pdf)
    for type in ["image/png", "image/jpeg", "image/gif", "image/heic", "image/tiff", "image/webp"] {
      #expect(ViewerFormat(mediaType: type) == .image)
    }
    #expect(ViewerFormat(mediaType: "image/svg+xml") == .svg)
    #expect(ViewerFormat(mediaType: "text/html; charset=utf-8") == .html)
    #expect(ViewerFormat(mediaType: "Text/Markdown") == .markdown)
    #expect(ViewerFormat(mediaType: "text/css") == .other)
    #expect(ViewerFormat(mediaType: "application/octet-stream") == .other)
    #expect(ViewerFormat(mediaType: "") == .other)
    #expect(ViewerFormat(fileName: "concepts.SVG") == .svg)
    #expect(ViewerFormat(fileName: "a.b.md") == .markdown)
    #expect(ViewerFormat(fileName: "photo.jpeg") == .image)
    #expect(ViewerFormat(fileName: "report.pdf") == .pdf)
    #expect(ViewerFormat(fileName: "index.htm") == .html)
    #expect(ViewerFormat(fileName: "notes.txt") == .other)
    #expect(ViewerFormat(fileName: "Makefile") == .other)
  }

  // MARK: The assembly

  private func chunk(_ seq: Int, _ index: Int, of count: Int, _ text: String) -> ViewerContentChunk
  {
    ViewerContentChunk(
      seq: seq, path: "a.md", mediaType: Viewer.markdown, size: 0, chunk: index, chunks: count,
      data: Data(text.utf8))
  }

  @Test func aFileInSeveralChunksIsWholeAtItsLast() {
    var assembly = ViewerAssembly()
    #expect(assembly.take(chunk(1, 0, of: 3, "ab")) == nil)
    #expect(assembly.take(chunk(1, 1, of: 3, "cd")) == nil)
    #expect(assembly.take(chunk(1, 2, of: 3, "e"))?.data == Data("abcde".utf8))
  }

  @Test func aNewerReadingMidSendDropsTheUnfinishedOne() {
    var assembly = ViewerAssembly()
    #expect(assembly.take(chunk(1, 0, of: 3, "old")) == nil)
    #expect(assembly.take(chunk(2, 0, of: 2, "ne")) == nil)
    #expect(assembly.take(chunk(1, 1, of: 3, "stale")) == nil, "the old reading's chunk: skipped")
    #expect(assembly.take(chunk(2, 1, of: 2, "w"))?.data == Data("new".utf8))
    #expect(assembly.take(chunk(3, 0, of: 1, "whole"))?.data == Data("whole".utf8))
  }

  @Test func aGapNeverCompletes() {
    var assembly = ViewerAssembly()
    #expect(assembly.take(chunk(1, 0, of: 3, "a")) == nil)
    #expect(assembly.take(chunk(1, 2, of: 3, "c")) == nil)
    #expect(assembly.take(chunk(1, 1, of: 3, "b")) == nil)
    #expect(assembly.take(chunk(1, 2, of: 3, "c")) == nil)
  }

  @Test func anEmptyFileIsOneEmptyChunk() {
    var assembly = ViewerAssembly()
    #expect(assembly.take(chunk(1, 0, of: 1, ""))?.data == Data())
  }

  @Test func resourcesGatherById() {
    var assembly = ViewerAssembly()
    let part = { (id: String, index: Int, text: String) in
      ViewerResourceChunk(
        id: id, path: "\(id).png", mediaType: Viewer.png, chunk: index, chunks: 2,
        data: Data(text.utf8))
    }
    #expect(assembly.take(part("r1", 0, "a")) == nil)
    #expect(assembly.take(part("r2", 0, "x")) == nil)
    #expect(assembly.take(part("r1", 1, "b"))?.data == Data("ab".utf8))
    assembly.drop(resource: "r2")
    #expect(assembly.take(part("r2", 1, "y")) == nil, "dropped: its second chunk has no first")
    #expect(assembly.take(part("r3", 0, "p")) == nil)
    assembly.dropResources()
    #expect(assembly.take(part("r3", 1, "q")) == nil)
  }

  // MICA's side: `open-file-viewer`, and the line it leaves in the transcript.

  @Test func openFileDecodes() {
    #expect(
      MicaMessage(line: #"{"type":"open-file-viewer","path":"docs/images/concepts.svg"}"#)
        == .openFile(path: "docs/images/concepts.svg"))
    #expect(
      MicaMessage(line: #"{"type":"open-file-viewer"}"#) == .unknown(type: "open-file-viewer"))
    #expect(
      MicaMessage(line: #"{"type":"open-file","path":"docs/images/concepts.svg"}"#)
        == .unknown(type: "open-file"), "the old name is no longer read")
  }

  @Test func openFileCarriesWindowWhenAsked() {
    #expect(
      MicaMessage(line: #"{"type":"open-file-viewer","path":"a.svg","window":true}"#)
        == .openFile(path: "a.svg", window: true))
    #expect(
      MicaMessage(line: #"{"type":"open-file-viewer","path":"a.svg","window":false}"#)
        == .openFile(path: "a.svg", window: false))
    #expect(
      MicaMessage(line: #"{"type":"open-file-viewer","path":"a.svg"}"#)
        == .openFile(path: "a.svg", window: false), "an older MICA sends none: false")
    #expect(
      MicaMessage(line: #"{"type":"open-file-viewer","path":"a.svg"}"#)
        != .openFile(path: "a.svg", window: true))
  }

  /// The event draws no row; the harness's own notice is the line, so one open is one row.
  @MainActor @Test func oneOpenIsOneRowWithTheLink() throws {
    let transcript = MicaTranscript()
    transcript.apply(.message(.openFile(path: "docs/images/concepts.svg")))
    #expect(transcript.entries.isEmpty, "the event itself draws nothing")
    transcript.apply(
      .message(
        try #require(MicaMessage(
          line:
            #"{"type":"notice","text":"Opened a viewer: docs/images/concepts.svg","voice":"harness","blank_after":false}"#
        ))))
    #expect(transcript.entries.count == 1)
    let content = try #require(transcript.entries.last?.content)
    #expect(content == .notice("Opened a viewer: docs/images/concepts.svg", .harness, nil))
    #expect(MicaTranscript.viewerPath(ofNotice: content) == "docs/images/concepts.svg")
    #expect(
      MicaTranscript.viewerPath(ofNotice: .notice("Opened a viewer: ", .harness, .info)) == nil)
    #expect(MicaTranscript.viewerPath(ofNotice: .notice("Opened a viewer: a.md", .plain)) == nil)
    #expect(MicaTranscript.viewerPath(ofNotice: .answer("Opened a viewer: a.md")) == nil)
  }
}
