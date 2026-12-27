#if canImport(WebKit)
  import Foundation
  import Testing

  @testable import MacsSharedSwiftUI

  /// The viewer's web view keeps showing the file: a dead web process and a lost scroll
  /// query must not leave a page blank or stale (070947).
  @MainActor
  struct ViewerWebControllerTests {
    /// A controller whose first document has loaded.
    private func loaded() async throws -> ViewerWebController {
      let rules = FileManager.default.temporaryDirectory
        .appendingPathComponent("viewer-rules-\(UUID().uuidString)")
      try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
      let controller = ViewerWebController(rulesDirectory: rules) { _ in
        (Data("<p>a</p>".utf8), "text/html")
      }
      await withCheckedContinuation { continuation in
        controller.onLoaded = {
          controller.onLoaded = {}
          continuation.resume()
        }
        controller.show(document: "docs/a.md", revision: 1)
      }
      return controller
    }

    @Test func aDeadWebProcessIsReloadedOnceForARevision() async throws {
      let controller = try await loaded()
      controller.webViewWebContentProcessDidTerminate(controller.webView)
      #expect(controller.reloads == 1)
      #expect(controller.failure == nil)

      controller.webViewWebContentProcessDidTerminate(controller.webView)
      #expect(controller.reloads == 1, "a second death in the same revision isn't reloaded")
      #expect(controller.failure != nil, "and it says so")
    }

    @Test func aDeathOfAnotherDocumentAtTheSameRevisionIsItsFirst() async throws {
      let controller = try await loaded()
      controller.webViewWebContentProcessDidTerminate(controller.webView)
      controller.show(document: "docs/b.md", revision: 1)
      controller.webViewWebContentProcessDidTerminate(controller.webView)
      #expect(controller.reloads == 2, "each document's first death is reloaded")
      #expect(controller.failure == nil)
    }

    @Test func aNewRevisionGetsItsOneReloadAfterADeadProcess() async throws {
      let controller = try await loaded()
      controller.webViewWebContentProcessDidTerminate(controller.webView)
      controller.queryScroll = { $0([0, 0]) }
      controller.show(document: "docs/a.md", revision: 2)
      controller.webViewWebContentProcessDidTerminate(controller.webView)
      #expect(controller.reloads == 3, "the first death, the new revision, its first death")
    }

    @Test func aScrollQueryThatNeverAnswersStillReloads() async throws {
      let controller = try await loaded()
      controller.queryScroll = { _ in }
      controller.scrollQueryTimeout = .milliseconds(50)
      controller.show(document: "docs/a.md", revision: 2)
      #expect(controller.reloads == 0)
      try await Task.sleep(for: .milliseconds(400))
      #expect(controller.reloads == 1)
    }

    @Test func aScrollQueryThatAnswersReloadsOnlyOnce() async throws {
      let controller = try await loaded()
      controller.queryScroll = { $0([0, 12]) }
      controller.scrollQueryTimeout = .milliseconds(50)
      controller.show(document: "docs/a.md", revision: 2)
      try await Task.sleep(for: .milliseconds(400))
      #expect(controller.reloads == 1, "the timer finds the reload done")
    }
  }
#endif
