import Foundation
import MamaProtocol
import Testing

struct WireTests {
  static func fixture(_ name: String) throws -> URL {
    try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
  }

  static func catalog() throws -> [String] {
    try String(contentsOf: fixture("protocol-fixtures.jsonl"), encoding: .utf8)
      .split(separator: "\n").map(String.init)
  }

  // MARK: The catalog

  /// Every line of fx-macromail's catalog is either a request MACS sends or an event it
  /// knows: nothing decodes to `.unknown` or fails to decode.
  @Test func everyCatalogLineDecodes() throws {
    let lines = try Self.catalog()
    #expect(!lines.isEmpty)
    for line in lines {
      if MacromailRequest(line: line) != nil { continue }
      let event = try #require(MacromailEvent(line: line), "not an event: \(line)")
      if case .unknown(let type) = event {
        Issue.record("the catalog's \(type) decodes to .unknown: \(line)")
      }
    }
  }

  /// Every request MACS can send is in the catalog, spelled exactly as MACS writes it.
  @Test func everyRequestIsTheCatalogsSpelling() throws {
    let lines = Set(try Self.catalog())
    for request in [MacromailRequest.restart, .collectDeliver] {
      #expect(lines.contains(request.wireLine), "\(request.wireLine) isn't in the catalog")
      #expect(MacromailRequest(line: request.wireLine) == request)
    }
  }

  /// Each event type in the catalog, decoded field for field.
  @Test func theCatalogsEventsDecodeInFull() throws {
    let events = try Self.catalog().compactMap { line -> MacromailEvent? in
      MacromailRequest(line: line) == nil ? MacromailEvent(line: line) : nil
    }
    let fxAgents = "/Users/me/Development/fx-agents"
    #expect(
      events == [
        .hello(version: "0.1.0", protocolVersion: 1, intervalSeconds: 1),
        .microboxes([
          Microbox(
            path: "\(fxAgents)/scopes/fx-macroscope", address: "macs", inbox: 2,
            recipient: "2026-11-05-100000+1100",
            inboxMessages: [
              InboxMessage(id: "20261031091422-isos-macs.md"),
              InboxMessage(
                id: "20261106021500-miha-macs.md", fromConversation: "2026-11-06-130102+1100",
                toConversation: "2026-11-06-120000+1100", subject: "Routing agreed", urgent: true,
                fromAgent: "miha/130102", toAgent: "macs/boss"),
              // `kept` and `low` (fx-macromail 3.x) are not decoded here: no client reads them yet.
              InboxMessage(id: "20261106030000-miha-macs.md", subject: "Back to it"),
              InboxMessage(id: "20261106040000-miha-macs.md", subject: "FYI"),
            ]),
          Microbox(path: "\(fxAgents)/microagent/fx-microharness", address: "miha", waiting: 1, held: 1),
          Microbox(path: "/tmp/broken", state: .badConfig, detail: "no address"),
        ]),
        .delivered(
          Delivery(
            id: "20261031094458-miha-macs.md", from: "miha", to: "macs",
            fromPath: "\(fxAgents)/microagent/fx-microharness/.microspace/mail/archive/20261031094458-miha-macs.md",
            toPath: "\(fxAgents)/scopes/fx-macroscope/.microspace/mail/inbox/20261031094458-miha-macs.md",
            at: "2026-10-31T09:45:00+00:00", subject: "Backlog summary",
            inReplyTo: "20261031091422-macs-miha.md")),
        .delivered(
          Delivery(
            id: "20261106021500-miha-macs.md", from: "miha", to: "macs",
            fromPath:
              "\(fxAgents)/microagent/fx-microharness/.microspace/mail/archive/20261106021500-miha-macs.md",
            toPath:
              "\(fxAgents)/scopes/fx-macroscope/.microspace/mail/inbox/20261106021500-miha-macs.md",
            at: "2026-11-06T13:15:00+11:00", subject: "Routing agreed",
            inReplyTo: "20261106020000-macs-miha.md",
            toMicrobox: "\(fxAgents)/scopes/fx-macroscope",
            recipient: "2026-11-05-100000+1100", fromConversation: "2026-11-06-130102+1100",
            toConversation: "2026-11-06-120000+1100", urgent: true,
            fromAgent: "miha/130102", toAgent: "macs/boss")),
        .delivered(
          Delivery(
            id: "20261106040000-miha-macs.md", from: "miha", to: "macs",
            fromPath:
              "\(fxAgents)/microagent/fx-microharness/.microspace/mail/archive/20261106040000-miha-macs.md",
            toPath:
              "\(fxAgents)/scopes/fx-macroscope/.microspace/mail/inbox/20261106040000-miha-macs.md",
            at: "2026-11-06T13:20:00+11:00", subject: "FYI")),
        .held(
          Hold(
            id: "20261031100000-miha-isos.md",
            path: "\(fxAgents)/microagent/fx-microharness/.microspace/mail/outbox/20261031100000-miha-isos.md",
            reason: .unknownAddress, detail: "no microbox has the address 'isos'",
            subject: "Front end wants a redraw")),
        .held(
          Hold(
            id: "20261031100500-miha-macs.md",
            path: "\(fxAgents)/microagent/fx-microharness/.microspace/mail/outbox/20261031100500-miha-macs.md",
            reason: .badEnvelope)),
        .withdrawn(
          id: "20261031100000-miha-isos.md",
          path: "\(fxAgents)/microagent/fx-microharness/.microspace/mail/outbox/20261031100000-miha-isos.md"),
        .error(message: "unknown message type 'frobnicate'"),
        .bye,
      ])
  }

  // MARK: Additive-first

  @Test func unknownTypesAndIncompleteKnownOnesAreUnknown() {
    #expect(MacromailEvent(line: #"{"type":"frobnicated"}"#) == .unknown(type: "frobnicated"))
    #expect(MacromailEvent(line: #"{"type":"held","id":"m.md"}"#) == .unknown(type: "held"))
    #expect(MacromailEvent(line: #"{"type":"hello","version":"1"}"#) == .unknown(type: "hello"))
    #expect(MacromailEvent(line: #"{"type":"error"}"#) == .unknown(type: "error"))
  }

  @Test func linesThatArentProtocolDecodeToNothing() {
    #expect(MacromailEvent(line: "Last login: today") == nil)
    #expect(MacromailEvent(line: #"{"kind":"hello"}"#) == nil)
    #expect(MacromailEvent(line: "[1,2]") == nil)
    #expect(MacromailRequest(line: #"{"type":"bye"}"#) == nil)
  }

  @Test func unknownFieldsAreIgnoredAndOptionalOnesDefault() {
    #expect(
      MacromailEvent(line: #"{"type":"hello","version":"9","protocol":1,"interval_seconds":2,"colour":"red"}"#)
        == .hello(version: "9", protocolVersion: 1, intervalSeconds: 2))
    #expect(
      MacromailEvent(line: #"{"type":"microboxes","microboxes":[{"path":"/a","state":"ok","waiting":0,"held":0,"inbox":0,"inbox_messages":[]}]}"#)
        == .microboxes([Microbox(path: "/a")]))
  }

  @Test func anInboxMessageCarriesItsSubjectAndWhetherItIsUrgent() throws {
    let line =
      #"{"type":"microboxes","microboxes":[{"path":"/a","state":"ok","waiting":0,"held":0,"inbox":4,"inbox_messages":[{"id":"m1","subject":"Stop: rows 10-40 are taken","urgent":true},{"id":"m2","urgent":false},{"id":"m3","subject":"Plain"},{"id":"m4","urgent":1}]}]}"#
    guard case .microboxes(let boxes)? = MacromailEvent(line: line) else {
      Issue.record("not microboxes")
      return
    }
    let messages = try #require(boxes.first?.inboxMessages)
    #expect(
      messages == [
        InboxMessage(id: "m1", subject: "Stop: rows 10-40 are taken", urgent: true),
        InboxMessage(id: "m2", urgent: false),
        InboxMessage(id: "m3", subject: "Plain"),
        InboxMessage(id: "m4"),
      ])
    #expect(messages.map(\.isUrgent) == [true, false, false, false])
  }

  @Test func aDeliveryCarriesWhetherItIsUrgent() {
    func delivered(_ extra: String) -> Delivery? {
      let line =
        #"{"type":"delivered","id":"m1.md","from":"arch","to":"macs","from_path":"/a","to_path":"/b","at":"2026-11-22T09:45:00+11:00"\#(extra)}"#
      guard case .delivered(let delivery)? = MacromailEvent(line: line) else { return nil }
      return delivery
    }
    #expect(delivered(#","urgent":true"#)?.urgent == true)
    #expect(delivered(#","urgent":true"#)?.isUrgent == true)
    #expect(delivered(#","urgent":false"#)?.isUrgent == false)
    #expect(delivered("")?.urgent == nil)
    #expect(delivered("")?.isUrgent == false)
    #expect(delivered(#","urgent":"yes""#)?.urgent == nil)
  }

  @Test func aMicroboxWithoutPathOrStateIsSkipped() {
    let line =
      #"{"type":"microboxes","microboxes":[{"state":"ok"},{"path":"/b"},{"path":"/c","state":"locked","waiting":0,"held":0,"inbox":0,"inbox_messages":[]}]}"#
    #expect(MacromailEvent(line: line) == .microboxes([Microbox(path: "/c", state: .locked)]))
  }

  @Test func aBooleanIsNeverANumber() {
    #expect(
      MacromailEvent(line: #"{"type":"hello","version":"1","protocol":true}"#)
        == .unknown(type: "hello"))
  }

  @Test func unknownStatesAndReasonsKeepTheirSpelling() {
    #expect(MicroboxState(wire: "frozen") == .other("frozen"))
    #expect(MicroboxState(wire: "frozen").wire == "frozen")
    #expect(HoldReason(wire: "too-big").label == "too big")
    for state in ["ok", "bad-config", "duplicate-address", "locked", "missing"] {
      #expect(MicroboxState(wire: state).wire == state)
      #expect(MicroboxState(wire: state) != .other(state))
    }
    for reason in [
      "bad-envelope", "wrong-sender", "unknown-address", "recipient-down", "self-addressed",
      "collision", "io-error",
    ] {
      #expect(HoldReason(wire: reason).wire == reason)
      #expect(HoldReason(wire: reason) != .other(reason))
    }
  }

  @Test func aHoldExplainsItself() {
    let bare = Hold(id: "m.md", path: "/p", reason: .badEnvelope)
    #expect(bare.explanation == "bad envelope")
    let detailed = Hold(id: "m.md", path: "/p", reason: .ioError, detail: "disk full")
    #expect(detailed.explanation == "io error: disk full")
  }

  @Test func aDeliveryTimeParsesWithItsOffset() throws {
    let delivery = Delivery(
      id: "m", from: "a", to: "b", fromPath: "/f", toPath: "/t", at: "2026-10-31T09:45:00+11:00")
    let date = try #require(delivery.date)
    #expect(date == Date(timeIntervalSince1970: 1_793_400_300))  // 2026-10-30T22:45:00Z
    var fractional = delivery
    fractional.at = "2026-10-31T09:45:00.250+11:00"
    #expect(fractional.date == Date(timeIntervalSince1970: 1_793_400_300.25))
    var junk = delivery
    junk.at = "yesterday"
    #expect(junk.date == nil)
  }
}
