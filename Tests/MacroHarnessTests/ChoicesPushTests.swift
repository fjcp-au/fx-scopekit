import Foundation
import MacsSharedCore
import Testing

@testable import MacroHarness

/// maha's choices (a summary's `pending`, and `decide` with a `choice`) and the `fx` of the
/// `cold-resume` and `limited` pushes, with the requests their actions send.
@Suite struct ChoicesPushTests {
  private static let cold = [
    ["id": "send", "label": "Send"], ["id": "compact", "label": "Compact first"],
    ["id": "cancel", "label": "Cancel"],
  ]

  // MARK: A summary's pending approval

  @Test func aPendingApprovalCarriesItsChoicesAndDefault() {
    let summary = HarnessSessionSummary(object: [
      "state": "approval",
      "pending": [
        "command": "resume on a cold cache", "ask": "77", "choices": Self.cold,
        "default": "compact",
      ],
    ])
    let pending = summary.pending
    #expect(pending?.command == "resume on a cold cache")
    #expect(pending?.choices?.items.map(\.id) == ["send", "compact", "cancel"])
    #expect(pending?.choices?.defaultID == "compact")
    #expect(pending?.choices?.choice(id: "compact")?.label == "Compact first")
  }

  @Test func aPlainPendingApprovalHasNoChoices() {
    let plain = HarnessPendingApproval(object: ["command": "ls", "ask": "7"])
    #expect(plain == HarnessPendingApproval(command: "ls", ask: "7"))
    #expect(plain?.choices == nil)
    // An empty list, or entries without an id, leave the approval y/N.
    #expect(
      HarnessPendingApproval(object: ["command": "ls", "ask": "7", "choices": [[String: String]]()])?
        .choices == nil)
    #expect(
      HarnessPendingApproval(object: ["command": "ls", "ask": "7", "choices": [["label": "x"]]])?
        .choices == nil)
  }

  @Test func aDefaultThatNamesNoChoiceReadsAsTheFirst() {
    let pending = HarnessPendingApproval(object: [
      "command": "c", "ask": "7", "choices": Self.cold, "default": "bogus",
    ])
    #expect(pending?.choices?.defaultID == "send")
    // A label that is missing says the id.
    let bare = HarnessPendingApproval(object: [
      "command": "c", "ask": "7", "choices": [["id": "go"]],
    ])
    #expect(bare?.choices?.items == [ApprovalChoice(id: "go", label: "go")])
  }

  // MARK: The request

  @Test func aChoiceIsADecideWithTheChoiceAdded() {
    let request = HarnessRequest.decideChoice(session: "s3", ask: "1794481363814", choice: "compact")
    #expect(
      request.wireLine(req: "d")
        == #"{"ask":"1794481363814","choice":"compact","decision":"approve","req":"d","session":"s3","type":"decide"}"#
    )
    #expect(request.session == "s3")
  }

  @Test func theRefusalForAnIdTheGateDidNotOfferIsRecognised() {
    let message = #"the approval 1794481363814 offers no choice "bogus""#
    #expect(HarnessDecideRefusal(message: message) == .noSuchChoice)
    #expect(HarnessDecideRefusal.noSuchChoice.words == "The approval doesn't offer that choice.")
    let line =
      #"{"type":"error","req":"d","session":"s3","message":"the approval 1794481363814 offers no choice \"bogus\""}"#
    #expect(HarnessDecideOutcome(replyLine: line) == .refused(.noSuchChoice))
  }

  @Test func decideWithAChoiceSendsItAndReadsTheAnswer() async {
    let sent = ClientTests.Recorder()
    let box = ClientTests.Box<HarnessClient?>(nil)
    let client = HarnessClient(
      write: { line in
        sent.write(line)
        let req = (try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])?["req"]
        if let req = req as? String {
          box.value?.receive(
            line:
              #"{"type":"decided","req":"\#(req)","session":"s3","ask":"77","decision":"approve"}"#)
        }
      },
      deliver: sent.deliver)
    box.value = client
    #expect(await client.decide(session: "s3", ask: "77", choice: "send") == .decided(.approve))
    #expect(sent.written[0].contains(#""type":"decide""#))
    #expect(sent.written[0].contains(#""choice":"send""#))
    #expect(sent.written[0].contains(#""decision":"approve""#))
  }

  // MARK: The push

  @Test func aSingleColdResumePushNamesItsGateAndChoices() throws {
    let userInfo: [AnyHashable: Any] = [
      "aps": ["category": "cold-resume"],
      "fx": [
        "harness": ["host": "mac"], "session": "s3", "kind": "agent", "ask": "77",
        "choices": Self.cold, "default": "send",
      ] as [String: Any],
    ]
    let push = try #require(HarnessLimitsPush(userInfo: userInfo))
    #expect(push.coldGates == [HarnessPushGate(session: "s3", ask: "77")])
    #expect(push.choices?.defaultID == "send")
    #expect(push.gates.isEmpty)
    #expect(push.answers(for: .compact) == [HarnessChoiceAnswer(session: "s3", ask: "77", choice: "compact")])
    #expect(push.answers(for: .send).map(\.choice) == ["send"])
    #expect(push.answers(for: .notNow).map(\.choice) == ["cancel"])
    #expect(push.answers(for: .tryNow).isEmpty)
    #expect(
      push.answers(for: .compact)[0].request
        == .decideChoice(session: "s3", ask: "77", choice: "compact"))
  }

  @Test func aCombinedColdResumePushAnswersEveryGate() throws {
    let push = HarnessLimitsPush(fx: [
      "harness": ["host": "mac"],
      "gates": [
        ["session": "s3", "ask": "77"], ["session": "s4", "ask": "78"],
        ["session": "s5"],  // no ask: dropped
      ],
    ])
    #expect(push.gates.count == 2)
    #expect(push.coldGates.map(\.session) == ["s3", "s4"])
    #expect(
      push.answers(for: .notNow)
        == [
          HarnessChoiceAnswer(session: "s3", ask: "77", choice: "cancel"),
          HarnessChoiceAnswer(session: "s4", ask: "78", choice: "cancel"),
        ])
  }

  @Test func theGatesWinOverASingleGate() {
    let push = HarnessLimitsPush(fx: [
      "session": "s1", "ask": "1", "gates": [["session": "s3", "ask": "77"]],
    ])
    #expect(push.coldGates == [HarnessPushGate(session: "s3", ask: "77")])
  }

  @Test func aLimitedPushNamesItsLimitAndAgents() throws {
    let push = try #require(
      HarnessLimitsPush(userInfo: [
        "fx": [
          "harness": ["host": "mac"],
          "limit": ["kind": "window", "resets_at": 1_795_688_400, "topup": true],
          "try_now": true,
          "agents": [
            ["session": "s2", "microspace": "arch", "stamp": "2026-11-26-091500+1100-comms"],
            ["session": "s9", "microspace": ".", "stamp": "2026-11-26-101500+1100-x"],
            ["session": "s7", "microspace": "no-stamp"],
          ],
        ] as [String: Any]
      ]))
    #expect(
      push.limit
        == LimitStatus(
          kind: .window, resetsAt: Date(timeIntervalSince1970: 1_795_688_400), topup: true))
    #expect(push.tryNow)
    #expect(!push.ended)
    #expect(push.offersTryNow)
    #expect(push.agents.count == 2)
    #expect(push.agents[0].target == ResumeTarget(microspace: "arch", stamp: "2026-11-26-091500+1100-comms"))
    #expect(push.coldGates.isEmpty)
    // Try now sends a resume-go naming each agent, to the resume session.
    let requests = push.resumeGoRequests(resumeSession: "s1")
    #expect(requests.count == 2)
    #expect(requests.allSatisfy { $0.session == "s1" })
    guard case .input(_, let payload) = requests[1] else {
      Issue.record("an input")
      return
    }
    let object = try #require(
      JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: String])
    #expect(
      object == ["type": "resume-go", "microspace": ".", "stamp": "2026-11-26-101500+1100-x"])
    #expect(push.answers(for: .tryNow).isEmpty)
  }

  @Test func aLimitThatHasLiftedOffersNoTryNow() {
    let push = HarnessLimitsPush(fx: [
      "limit": ["kind": "credit"], "try_now": true, "ended": true,
      "agents": [["session": "s2", "microspace": "arch", "stamp": "x"]],
    ])
    #expect(push.ended)
    #expect(!push.offersTryNow)
    #expect(push.resumeGoPayloads.isEmpty)
    #expect(push.limit == LimitStatus(kind: .credit))
  }

  @Test func tryNowSendsNothingWhenThePushDidNotOfferIt() {
    // The action is on every `limited` notification, so a tap is judged by the payload.
    let agents = [["session": "s2", "microspace": "arch", "stamp": "x"]]
    let off = HarnessLimitsPush(fx: ["limit": ["kind": "window"], "try_now": false, "agents": agents])
    #expect(!off.offersTryNow)
    #expect(off.resumeGoPayloads.isEmpty)
    #expect(off.resumeGoRequests(resumeSession: "s1").isEmpty)
    let missing = HarnessLimitsPush(fx: ["limit": ["kind": "window"], "agents": agents])
    #expect(missing.resumeGoPayloads.isEmpty)
    let on = HarnessLimitsPush(fx: ["try_now": true, "agents": agents])
    #expect(on.resumeGoPayloads.count == 1)
  }

  @Test func aPushWithoutAnFxOrWithOldFieldsReadsAsEmpty() {
    #expect(HarnessLimitsPush(userInfo: ["aps": ["alert": "hi"]]) == nil)
    let old = HarnessLimitsPush(fx: ["harness": ["host": "mac"], "session": "s3", "kind": "agent"])
    #expect(old == HarnessLimitsPush())
    #expect(old.coldGates.isEmpty)
    #expect(!old.offersTryNow)
  }

  // MARK: The actions

  @Test func eachCategoryListsItsActionsInOrder() {
    #expect(HarnessPushAction.actions(forCategory: "cold-resume") == [.compact, .send, .notNow])
    #expect(HarnessPushAction.actions(forCategory: "limited") == [.tryNow])
    #expect(HarnessPushAction.actions(forCategory: "approval").isEmpty)
    #expect(HarnessPushAction.coldResumeCategory == "cold-resume")
    #expect(HarnessPushAction.limitedCategory == "limited")
    for action in HarnessPushAction.allCases {
      #expect(HarnessPushAction.actions(forCategory: action.category).contains(action))
      #expect(HarnessPushAction(rawValue: action.rawValue) == action)
    }
  }

  @Test func actionTitlesAndChoicesAreTheGatesOwn() {
    #expect(HarnessPushAction.compact.title == "Compact first")
    #expect(HarnessPushAction.send.title == "Send")
    #expect(HarnessPushAction.notNow.title == "Not now")
    #expect(HarnessPushAction.tryNow.title == "Try now")
    #expect(HarnessPushAction.compact.choiceID == ApprovalChoices.compact)
    #expect(HarnessPushAction.send.choiceID == ApprovalChoices.send)
    #expect(HarnessPushAction.notNow.choiceID == ApprovalChoices.cancel)
    #expect(HarnessPushAction.tryNow.choiceID == nil)
  }

  // MARK: The yes/no/cancel question

  private static func choices(_ ids: [String]) -> ApprovalChoices? {
    ApprovalChoices(items: ids.map { ApprovalChoice(id: $0, label: $0) })
  }

  @Test func yesNoCancelActionsAnswerWithTheirChoice() {
    #expect(
      HarnessPushAction.actions(forCategory: "yes-no-cancel") == [.yes, .no, .cancel])
    #expect(HarnessPushAction.yesNoCancelCategory == "yes-no-cancel")
    #expect(HarnessPushAction.yes.rawValue == "yes-no-cancel-yes")
    #expect(HarnessPushAction.yes.title == "Yes")
    #expect(HarnessPushAction.no.title == "No")
    #expect(HarnessPushAction.cancel.title == "Cancel")
    #expect(HarnessPushAction.yes.choiceID == "yes")
    #expect(HarnessPushAction.no.choiceID == "no")
    #expect(HarnessPushAction.cancel.choiceID == ApprovalChoices.cancel)
    #expect(HarnessPushAction.notNow.choiceID == HarnessPushAction.cancel.choiceID)
  }

  @Test func theChoiceSetPicksTheCategory() {
    #expect(
      HarnessPushAction.category(forChoices: Self.choices(["yes", "no", "cancel"]))
        == "yes-no-cancel")
    #expect(
      HarnessPushAction.category(forChoices: Self.choices(["cancel", "no", "yes"]))
        == "yes-no-cancel")
    #expect(
      HarnessPushAction.category(forChoices: Self.choices(["send", "compact", "cancel"])) == nil,
      "a different set from mitp's four")
    #expect(
      HarnessPushAction.category(forChoices: Self.choices(["send", "compact", "clear", "cancel"]))
        == "cold-resume")
    #expect(HarnessPushAction.category(forChoices: Self.choices(["yes", "no"])) == nil)
    #expect(HarnessPushAction.category(forChoices: nil) == nil)
  }

  @Test func theCardNamesTheQuestionPlainly() {
    let yn = Self.choices(["yes", "no", "cancel"])
    let q = ApprovalChoices.card(command: "ask-yes-no: Ship it?", choices: yn)
    #expect(q.heading == "Question" && q.text == "Ship it?" && q.plain)
    let other = ApprovalChoices.card(command: "ask-yes-no: x", choices: Self.choices(["send", "cancel"]))
    #expect(other.heading == "Choose" && other.text == "ask-yes-no: x" && !other.plain)
    let plain = ApprovalChoices.card(command: "git push", choices: nil)
    #expect(plain.heading == "Approve?" && plain.text == "git push" && !plain.plain)
    #expect(ApprovalChoices.label(forID: "no") == "No")
    #expect(ApprovalChoices.label(forID: "send") == "Send")
    #expect(ApprovalChoices.label(forID: "zzz") == "zzz")
  }
}
