import Foundation
import MacroHarness
import MacsSharedCore
import Testing

/// The agent's place on the harness wire (fx-microprotocol 6.14.0, `docs/place.md`, and arch's
/// `docs/2026-11-27-agent-location-design.md`, scki loc): the `place` and `place-source`
/// requests, `share`'s `place_source`, the `place-set`, `place-offered`, `place-changed` and
/// `place-source` events, the `place` feature, and the audit `place` entries. The maha client
/// wire has no published document yet: those lines are the design's.
struct PlaceWireTests {
  private static let perth = Place(
    lat: -35.28100, lon: 149.128, accuracyM: 12, locality: "Canberra", region: "Australian Capital Territory",
    country: "Australia", timeZone: "Australia/Perth", at: "2026-11-27T22:41:07+08:00")

  private func object(_ line: String) throws -> NSDictionary {
    try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? NSDictionary)
  }

  // MARK: Requests

  @Test func aPlaceRequestCarriesTheDeviceItsModelAndThePlace() throws {
    let line = HarnessRequest.place(device: "D-1", deviceName: "iPhone 17 Pro", place: Self.perth)
      .wireLine(req: "p1")
    let sent = try object(line)
    #expect(sent["type"] as? String == "place")
    #expect(sent["req"] as? String == "p1")
    #expect(sent["device"] as? String == "D-1")
    #expect(sent["device_name"] as? String == "iPhone 17 Pro")
    #expect(try object(line)["place"] as? NSDictionary == Self.perth.object as NSDictionary)
  }

  @Test func withdrawingAPlaceSendsNull() {
    #expect(
      HarnessRequest.place(device: "D-1", deviceName: "iPhone", place: nil).wireLine(req: "p2")
        == #"{"device":"D-1","device_name":"iPhone","place":null,"req":"p2","type":"place"}"#)
  }

  @Test func theSourceIsChosenByDeviceOrClearedWithNull() {
    #expect(
      HarnessRequest.placeSource(device: "D-1").wireLine(req: "s1")
        == #"{"device":"D-1","req":"s1","type":"place-source"}"#)
    #expect(
      HarnessRequest.placeSource(device: nil).wireLine(req: "s2")
        == #"{"device":null,"req":"s2","type":"place-source"}"#)
  }

  @Test func shareNamesThePlaceSourceOnlyWhenGivenOne() {
    #expect(
      HarnessRequest.share(port: nil, token: "t").wireLine(req: nil)
        == #"{"token":"t","type":"share"}"#, "as before")
    #expect(
      HarnessRequest.share(port: 1, token: "t", placeSource: "D-1").wireLine(req: nil)
        == #"{"place_source":"D-1","port":1,"token":"t","type":"share"}"#)
  }

  @Test func theNewRequestsAreAboutNoSession() {
    #expect(HarnessRequest.place(device: "d", deviceName: "n", place: nil).session == nil)
    #expect(HarnessRequest.placeSource(device: nil).session == nil)
  }

  // MARK: Events

  @Test func aPlaceSetAnswersItsRequest() {
    let message = HarnessMessage(line: #"{"type":"place-set","req":"p1"}"#)
    #expect(message == .placeSet(req: "p1"))
    #expect(message?.req == "p1")
  }

  @Test func aPlaceOfferedNamesTheDeviceAndItsModel() {
    let message = HarnessMessage(
      line: #"{"type":"place-offered","device":"D-1","device_name":"iPhone 17 Pro"}"#)
    #expect(message == .placeOffered(device: "D-1", deviceName: "iPhone 17 Pro"))
    #expect(
      HarnessMessage(line: #"{"type":"place-offered","device":"D-1"}"#)
        == .unknown(type: "place-offered"))
  }

  @Test func aPlaceChangedCarriesThePlaceOrTheReasonItIsGone() throws {
    let line =
      #"{"type":"place-changed","place":{"lat":-35.28100,"lon":149.128,"accuracy_m":12,"locality":"Canberra","region":"Australian Capital Territory","country":"Australia","time_zone":"Australia/Perth","at":"2026-11-27T22:41:07+08:00","source":"iphone"}}"#
    #expect(HarnessMessage(line: line) == .placeChanged(place: Self.perth, why: nil))
    #expect(
      HarnessMessage(line: #"{"type":"place-changed","place":null,"why":"stale"}"#)
        == .placeChanged(place: nil, why: .stale))
    #expect(
      HarnessMessage(line: #"{"type":"place-changed","place":null,"why":"off"}"#)
        == .placeChanged(place: nil, why: .off))
    #expect(
      HarnessMessage(line: #"{"type":"place-changed","place":null,"why":"moved"}"#)
        == .placeChanged(place: nil, why: .other), "a reason from the future reads as other")
    #expect(
      HarnessMessage(line: #"{"type":"place-changed","place":null}"#)
        == .placeChanged(place: nil, why: .off), "no reason reads as off (place.md)")
  }

  @Test func aPlaceChangedWithAnInvalidOrAbsentPlaceIsSkipped() {
    let off =
      #"{"type":"place-changed","place":{"lat":95,"lon":0,"accuracy_m":1,"time_zone":"Europe/Paris","at":"2026-11-27T15:20:00+01:00","source":"iphone"}}"#
    #expect(HarnessMessage(line: off) == .unknown(type: "place-changed"), "off the Earth")
    #expect(
      HarnessMessage(line: #"{"type":"place-changed","place":{"lat":1}}"#)
        == .unknown(type: "place-changed"), "missing fields")
    #expect(HarnessMessage(line: #"{"type":"place-changed"}"#) == .unknown(type: "place-changed"))
  }

  @Test func aPlaceSourceEchoNamesTheDeviceChosenOrNone() {
    let chosen = HarnessMessage(line: #"{"type":"place-source","req":"s1","device":"D-1"}"#)
    #expect(chosen == .placeSourceSet(req: "s1", device: "D-1"))
    #expect(chosen?.req == "s1")
    #expect(
      HarnessMessage(line: #"{"type":"place-source","req":"s2","device":null}"#)
        == .placeSourceSet(req: "s2", device: nil))
  }

  @Test func theEventsAreAboutNoSession() {
    #expect(HarnessMessage(line: #"{"type":"place-set","req":"p1"}"#)?.session == nil)
    #expect(
      HarnessMessage(line: #"{"type":"place-changed","place":null,"why":"off"}"#)?.session == nil)
  }

  // MARK: The feature and the calls

  private static let hello =
    #"{"type":"hello","protocol":1,"version":"1.150.0","kinds":["agent"],"root":"/r","client":1,"features":["restart-agent","place"]}"#
  private static let helloWithout =
    #"{"type":"hello","protocol":1,"version":"1.140.0","kinds":["agent"],"root":"/r","client":1,"features":["restart-agent"]}"#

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

  @Test func theFeatureOffersThePlace() {
    #expect(HarnessFeature.place == "place")
    #expect(client(hello: Self.hello, answer: "{}").canPlace)
    #expect(!client(hello: Self.helloWithout, answer: "{}").canPlace)
    #expect(!client(hello: nil, answer: "{}").canPlace, "before the hello")
  }

  @Test func aPlaceIsReportedAndTheHarnessWordsAnyRefusal() async {
    let ok = client(hello: Self.hello, answer: #"{"type":"place-set","req":"REQ"}"#)
    if case .failure = await ok.place(device: "D", deviceName: "iPhone", place: Self.perth) {
      Issue.record("a place-set is a success")
    }
    let refused = client(
      hello: Self.hello,
      answer: #"{"type":"error","req":"REQ","message":"not the source","reason":"not-the-source"}"#)
    if case .failure(let failure) = await refused.place(
      device: "D", deviceName: "iPhone", place: nil)
    {
      #expect(failure == HarnessCallFailure(message: "not the source", reason: "not-the-source"))
    } else {
      Issue.record("a refusal is a failure")
    }
  }

  @Test func withoutTheFeatureNothingIsSent() async {
    let written = Written()
    let old = client(hello: Self.helloWithout, answer: "{}", written: written)
    if case .failure(let failure) = await old.place(device: "D", deviceName: "n", place: nil) {
      #expect(failure.message == "the hub does not offer place")
    } else {
      Issue.record("an old hub offers no place")
    }
    if case .failure = await old.placeSource(device: nil) {
    } else {
      Issue.record("an old hub offers no place source")
    }
    #expect(written.count == 0)
  }

  @Test func theSourceChosenComesBack() async {
    let chosen = client(
      hello: Self.hello, answer: #"{"type":"place-source","req":"REQ","device":"D-1"}"#)
    if case .success(let device) = await chosen.placeSource(device: "D-1") {
      #expect(device == "D-1")
    } else {
      Issue.record("an echo is a success")
    }
  }

  // MARK: The audit entries

  private func entry(_ fields: [String: AuditValue]) -> AuditEntry {
    AuditEntry(
      seq: 9, at: "2026-11-27 22:41:07+11:00", kind: "place", agent: nil, conversation: nil,
      fields: fields)
  }

  @Test func thePlaceKindIsKnownAndNeverNotableRoutineOrAnAlert() {
    #expect(AuditKind.place == "place")
    #expect(AuditKind.known.contains("place"))
    for event in ["shared", "changed", "withdrawn", "refused"] {
      let e = entry(["event": .string(event)])
      #expect(!e.isNotable, "\(event)")
      #expect(!e.isRoutine, "\(event)")
      #expect(!e.isAlert, "\(event)")
    }
  }

  @Test func theRowsSayTheLocationNotThePlaceAndNameTheModel() {
    let model: [String: AuditValue] = ["source_name": .string("iPhone 17 Pro")]
    #expect(
      entry(model.merging(["event": .string("shared")]) { $1 }).eventHeadline
        == "Location shared from iPhone 17 Pro")
    #expect(
      entry(model.merging(["event": .string("changed")]) { $1 }).eventHeadline
        == "Location changed from iPhone 17 Pro")
    #expect(
      entry(model.merging(["event": .string("refused")]) { $1 }).eventHeadline
        == "Location refused from iPhone 17 Pro")
    #expect(entry(["event": .string("shared")]).eventHeadline == "Location shared")
    #expect(
      entry(["event": .string("withdrawn"), "why": .string("stale")]).eventHeadline
        == "Location withdrawn: not reported lately")
    #expect(
      entry(["event": .string("withdrawn"), "why": .string("off")]).eventHeadline
        == "Location withdrawn: sharing turned off")
    #expect(entry(["event": .string("withdrawn")]).eventHeadline == "Location withdrawn")
    #expect(entry(["event": .string("from-the-future")]).eventHeadline == nil)
    #expect(entry(["source_name": .string("")]).placeSourceName == nil)
  }
}
