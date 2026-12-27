import Foundation
import MicroProtocol
import Testing

/// The fields fx-microprotocol 1.109.0 added, all optional on the wire: `ask`,
/// `pause`, `usage_limits`, `origin`.
@MainActor
struct WireBatch1109Tests {
  private func running() -> MicaTranscript {
    let transcript = MicaTranscript()
    transcript.started()
    return transcript
  }

  private func apply(_ transcript: MicaTranscript, _ messages: MicaMessage...) {
    for message in messages { transcript.apply(.message(message)) }
  }

  // MARK: ask

  @Test func aGateCarriesItsAsk() {
    #expect(
      MicaMessage(line: #"{"type":"approve","command":"c","detail":"d","ask":"17"}"#)
        == .approve(command: "c", detail: "d", ask: "17"))
    #expect(
      MicaMessage(line: #"{"type":"reply","request":"q","ask":"18"}"#)
        == .reply(request: "q", ask: "18"))
    #expect(
      MicaMessage(line: #"{"type":"approve","command":"c","detail":"d"}"#)
        == .approve(command: "c", detail: "d"), "ask is optional")
    #expect(
      MicaMessage(line: #"{"type":"reply","request":"q","ask":5}"#)
        == .reply(request: "q"), "an ask of the wrong type is absent")
  }

  @Test func theTranscriptHoldsTheOpenGatesAsk() {
    let t = running()
    #expect(t.gateAsk == nil)
    apply(t, .approve(command: "c", detail: "d", ask: "17"))
    #expect(t.gate == .approve(command: "c", detail: "d"))
    #expect(t.gateAsk == "17")
    apply(t, .reply(request: "q"))
    #expect(t.gateAsk == nil, "a gate without an ask clears the last one")
    apply(t, .reply(request: "q", ask: "18"))
    #expect(t.gateAsk == "18")
    apply(t, .prompt(percent: 1, provider: "p", conversation: "c"))
    #expect(t.gateAsk == nil, "only an approve or reply gate has an ask")
  }

  // MARK: pause

  @Test func pauseIsAFeatureAndALine() {
    #expect(MicaInput.pause.wireLine == #"{"type":"pause"}"#)
    let t = running()
    apply(t, .hello(protocolVersion: 2, version: "1.109.0", features: []))
    #expect(!t.acceptsPause)
    let u = running()
    apply(u, .hello(protocolVersion: 2, version: "1.109.0", features: [MicaFeature.pause]))
    #expect(u.acceptsPause)
  }

  // MARK: usage_limits

  @Test func aProviderSaysWhetherItReportsUsageLimits() {
    #expect(
      MicaMessage(line: #"{"type":"provider-changed","name":"a","usage_limits":true}"#)
        == .providerChanged(name: "a", usageLimits: true))
    #expect(
      MicaMessage(line: #"{"type":"provider-changed","name":"a","usage_limits":false}"#)
        == .providerChanged(name: "a", usageLimits: false))
    #expect(
      MicaMessage(line: #"{"type":"provider-changed","name":"a"}"#)
        == .providerChanged(name: "a", usageLimits: nil))
    let t = running()
    #expect(t.providerReportsUsageLimits == nil)
    apply(t, .providerChanged(name: "a", usageLimits: true))
    #expect(t.providerReportsUsageLimits == true)
    apply(t, .providerChanged(name: "b", usageLimits: false))
    #expect(t.providerReportsUsageLimits == false)
    apply(t, .providerChanged(name: "c", usageLimits: nil))
    #expect(t.providerReportsUsageLimits == false, "silence keeps what was said")
  }

  @Test func aTieGoesToTheLaterArrival() {
    let first = MicaUsageLimits(source: "a", observedAt: Date(timeIntervalSince1970: 5), status: "first")
    let second = MicaUsageLimits(source: "a", observedAt: Date(timeIntervalSince1970: 5), status: "second")
    let older = MicaUsageLimits(source: "a", observedAt: Date(timeIntervalSince1970: 4))
    #expect(second.supersedes(first))
    #expect(MicaUsageLimits.keeping(second, over: first) == second)
    #expect(!older.supersedes(first))
    #expect(older.supersedes(nil))
    #expect(
      MicaUsageLimits(source: "b", observedAt: Date(timeIntervalSince1970: 1)).supersedes(first),
      "another source never competes")
  }

  // MARK: origin

  private static let mailEntry =
    #"{"type":"entry","entry":{"kind":"user","seq":23,"at":"2026-11-16T09:00:00+11:00","text":"check your macromail","origin":"mail"}}"#

  @Test func aUserEntryCarriesItsOrigin() {
    guard case .entry(let entry)? = MicaMessage(line: Self.mailEntry) else {
      Issue.record("not decoded")
      return
    }
    #expect(entry.origin == MicaOrigin.mail)
    guard
      case .entry(let plain)? = MicaMessage(
        line: #"{"type":"entry","entry":{"kind":"user","seq":1,"at":"t","text":"hi"}}"#)
    else {
      Issue.record("not decoded")
      return
    }
    #expect(plain.origin == nil)
  }

  // MARK: context (fx-microprotocol 4.3.0)

  @Test func aUserEntryCarriesItsContext() {
    let line =
      #"{"type":"entry","entry":{"kind":"user","seq":23,"at":"t","text":"hi","context":"[now: 2026-11-19 09:00:00+11:00 (Thu)]\n[cwd: $/]"}}"#
    guard case .entry(let entry)? = MicaMessage(line: line) else {
      Issue.record("not decoded")
      return
    }
    #expect(entry.context == "[now: 2026-11-19 09:00:00+11:00 (Thu)]\n[cwd: $/]")
    #expect(entry.body == .user(text: "hi"))
    let none = #"{"type":"entry","entry":{"kind":"user","seq":1,"at":"t","text":"hi"}}"#
    let empty = #"{"type":"entry","entry":{"kind":"user","seq":1,"at":"t","text":"hi","context":""}}"#
    for line in [none, empty] {
      guard case .entry(let plain)? = MicaMessage(line: line) else {
        Issue.record("not decoded")
        return
      }
      #expect(plain.context == nil)
    }
  }

  @Test func aLiveEntryWithAContextIsDrawnAsTypedWithItsChip() {
    let line =
      #"{"type":"entry","entry":{"kind":"user","seq":4,"at":"t","text":"hi\n\n[cwd: $/x/]","context":"[viewer: $/docs/c1.svg]\n[cwd: $/]"}}"#
    guard case .entry(let entry)? = MicaMessage(line: line) else {
      Issue.record("not decoded")
      return
    }
    let t = running()
    t.apply(.message(.entry(entry)))
    #expect(t.entries.map(\.content) == [.submission("hi\n\n[cwd: $/x/]"), .editorContext("c1.svg")])
  }

  @Test func aLineFromTheHarnessIsDrawnAsOne() {
    guard case .entry(let entry)? = MicaMessage(line: Self.mailEntry) else { return }
    let t = running()
    t.apply(.message(.entry(entry)))
    #expect(t.entries.map(\.content) == [.harnessLine("check your macromail", origin: "mail")])
    #expect(
      MicaInput.harnessLine("check your macromail", origin: "mail").wireLine
        == #"{"origin":"mail","text":"check your macromail","type":"line"}"#)
  }
}
