import Foundation
import Testing

@testable import MacroHarness

/// The MCP sign-in lines and the `mcp-token` feature (fx-macroharness `docs/protocol.md`, "MCP sign-ins").
struct McpSignInTests {
  private static let helloWith =
    #"{"type":"hello","protocol":1,"version":"1.141.0","kinds":["agent"],"root":"/r","client":1,"features":["mcp-token"]}"#
  private static let helloWithout =
    #"{"type":"hello","protocol":1,"version":"1.139.0","kinds":["agent"],"root":"/r","client":1,"features":[]}"#

  private func object(_ request: HarnessRequest, req: String? = nil) throws -> [String: Any] {
    let data = Data(request.wireLine(req: req).utf8)
    return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
  }

  @Test func aTokenAnswerIsWrittenAsTheDocsShowIt() throws {
    let request = HarnessRequest.mcpToken(
      key: "https://docs.example/mcp", authorization: McpAuthorization("Bearer abc"), state: .ok)
    let line = try object(request, req: "r1")
    #expect(line["type"] as? String == "mcp-token")
    #expect(line["key"] as? String == "https://docs.example/mcp")
    #expect(line["authorization"] as? String == "Bearer abc")
    #expect(line["state"] as? String == "ok")
    #expect(line["req"] as? String == "r1")
    #expect(request.session == nil)
  }

  @Test func noTokenIsANullAuthorization() throws {
    for (state, word) in [
      (McpTokenState.needsSignIn, "needs_sign_in"), (.refreshing, "refreshing"),
      (.needsFxmacroscope, "needs_fxmacroscope"), (.ok, "ok"),
    ] {
      let line = try object(.mcpToken(key: "k", authorization: nil, state: state))
      #expect(line["authorization"] is NSNull)
      #expect(line["state"] as? String == word)
    }
  }

  @Test func theSecretIsNeverPrinted() {
    let secret = McpAuthorization("Bearer very-secret")
    #expect(!"\(secret)".contains("very-secret"))
    #expect(!String(reflecting: secret).contains("very-secret"))
    let request = HarnessRequest.mcpToken(key: "k", authorization: secret, state: .ok)
    #expect(!"\(request)".contains("very-secret"))
  }

  @Test func aWantIsDecoded() throws {
    let line =
      #"{"type":"mcp-token-wanted","key":"https://docs.example/mcp","server":"docs","url":"https://docs.example/mcp","oauth":{"client_id":"c1","scopes":["read"]},"reason":"insufficient_scope","scope":"write"}"#
    guard
      case .mcpTokenWanted(let key, let server, let url, let oauth, let reason, let scope) =
        try #require(HarnessMessage(line: line))
    else {
      Issue.record("not a want")
      return
    }
    #expect(key == "https://docs.example/mcp")
    #expect(server == "docs")
    #expect(url == "https://docs.example/mcp")
    #expect(reason == .insufficientScope)
    #expect(scope == "write")
    let settings = try #require(
      try JSONSerialization.jsonObject(with: Data(oauth.utf8)) as? [String: Any])
    #expect(settings["client_id"] as? String == "c1")
  }

  @Test func theReasonsAndAMissingScope() throws {
    for (word, reason) in [
      ("startup", McpTokenReason.startup), ("unauthorized", .unauthorized),
      ("insufficient_scope", .insufficientScope), ("unknown", .unknown), ("later-word", .unknown),
    ] {
      let line =
        #"{"type":"mcp-token-wanted","key":"k","server":"s","url":"u","oauth":{},"reason":"\#(word)"}"#
      guard case .mcpTokenWanted(_, _, _, _, let got, let scope) = try #require(HarnessMessage(line: line))
      else {
        Issue.record("not a want")
        return
      }
      #expect(got == reason)
      #expect(scope == nil)
    }
  }

  @Test func aWantWithoutItsFieldsIsSkipped() throws {
    for line in [
      #"{"type":"mcp-token-wanted","server":"s","url":"u","oauth":{},"reason":"startup"}"#,
      #"{"type":"mcp-token-wanted","key":"k","server":"s","url":"u","reason":"startup"}"#,
    ] {
      guard case .unknown(let type) = try #require(HarnessMessage(line: line)) else {
        Issue.record("decoded")
        return
      }
      #expect(type == "mcp-token-wanted")
    }
  }

  @Test func loginAndLogoutAskedAreDecoded() throws {
    let login = try #require(
      HarnessMessage(line: #"{"type":"mcp-login-asked","key":"k","server":"docs"}"#))
    #expect(login == .mcpLoginAsked(key: "k", server: "docs"))
    let logout = try #require(
      HarnessMessage(line: #"{"type":"mcp-logout-asked","key":"k","server":"docs"}"#))
    #expect(logout == .mcpLogoutAsked(key: "k", server: "docs"))
    #expect(login.session == nil && login.req == nil)
    guard
      case .unknown = try #require(
        HarnessMessage(line: #"{"type":"mcp-login-asked","server":"docs"}"#))
    else {
      Issue.record("decoded without a key")
      return
    }
  }

  @Test func theFeatureOffersSignIn() {
    func client(_ hello: String?) -> HarnessClient {
      let client = HarnessClient(
        transport: DecideTests.Answering { _ in .failed("no reply") }, deliver: { _ in })
      if let hello { client.receive(line: hello) }
      return client
    }
    #expect(HarnessFeature.mcpToken == "mcp-token")
    #expect(client(Self.helloWith).canSignInMcp)
    #expect(!client(Self.helloWithout).canSignInMcp, "an older maha")
    #expect(!client(nil).canSignInMcp, "before the hello")
  }
}
