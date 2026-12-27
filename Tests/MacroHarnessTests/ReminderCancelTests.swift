import Foundation
import Testing

@testable import MacroHarness

/// `reminder-cancel` and the `reminders` feature (fx-microprotocol 8.11.0, `docs/scheduled-prompts.md`).
struct ReminderCancelTests {
  private static let helloWith =
    #"{"type":"hello","protocol":1,"version":"1.140.0","kinds":["agent"],"root":"/r","client":1,"features":["reminders"]}"#
  private static let helloWithout =
    #"{"type":"hello","protocol":1,"version":"1.139.0","kinds":["agent"],"root":"/r","client":1,"features":[]}"#

  private func client(hello: String?, written: Written = Written()) -> HarnessClient {
    let transport = DecideTests.Answering { _ in
      written.increment()
      return .failed("no reply")
    }
    let client = HarnessClient(transport: transport, deliver: { _ in })
    if let hello { client.receive(line: hello) }
    return client
  }

  final class Written: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int {
      get { lock.lock(); defer { lock.unlock() }; return value }
      set { lock.lock(); defer { lock.unlock() }; value = newValue }
    }
    func increment() { lock.lock(); value += 1; lock.unlock() }
  }

  @Test func theRequestIsWrittenAsTheDocsShowIt() throws {
    let cancel = HarnessRequest.reminderCancel(
      microspace: "/m", stamp: "2026-12-03-101010+0800", id: "20261202090000-k3f9")
    let data = Data(cancel.wireLine(req: "r1").utf8)
    let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: String])
    #expect(
      object == [
        "type": "reminder-cancel", "req": "r1", "microspace": "/m",
        "stamp": "2026-12-03-101010+0800", "id": "20261202090000-k3f9",
      ])
    #expect(cancel.session == nil, "about an agent by stamp, not a session")
  }

  @Test func theFeatureOffersCancel() {
    #expect(HarnessFeature.reminders == "reminders")
    #expect(client(hello: Self.helloWith).canCancelReminders)
    #expect(!client(hello: Self.helloWithout).canCancelReminders, "an older maha")
    #expect(!client(hello: nil).canCancelReminders, "before the hello")
  }

  @Test func cancellingSendsOneRequest() async throws {
    let written = Written()
    let client = client(hello: Self.helloWith, written: written)
    client.cancelReminder(microspace: "/m", stamp: "s", id: "i")
    for _ in 0..<100 where written.count == 0 { try await Task.sleep(for: .milliseconds(20)) }
    #expect(written.count == 1)
  }
}
