import Foundation

// The MCP sign-in lines between maha and its stdio client (fx-macroharness `docs/protocol.md`,
// "MCP sign-ins"; mitp 8.11.0): the client mirrors them, and macs signs in. The lines are
// `HarnessMessage.mcpTokenWanted`, `.mcpLoginAsked`, `.mcpLogoutAsked` and the request
// `HarnessRequest.mcpToken`, behind `HarnessFeature.mcpToken`.

/// A token's `Authorization` header value (`Bearer ...`). A secret: its description and its
/// debug form show the size only, so a log or a failed test never prints it.
public struct McpAuthorization: Equatable, Sendable, CustomStringConvertible,
  CustomDebugStringConvertible
{
  public let value: String

  public init(_ value: String) { self.value = value }

  public var description: String { "McpAuthorization(\(value.utf8.count) bytes)" }
  public var debugDescription: String { description }
}

/// The state a token answer reports (`state` on `mcp-token`).
public enum McpTokenState: String, Equatable, Sendable {
  case ok
  case needsSignIn = "needs_sign_in"
  case refreshing
  case needsFxmacroscope = "needs_fxmacroscope"
}

/// Why a token is wanted (`reason` on `mcp-token-wanted`); a word this client doesn't know
/// reads as `unknown`.
public enum McpTokenReason: Equatable, Sendable {
  case startup
  case unauthorized
  case insufficientScope
  case unknown

  init(wire: String) {
    switch wire {
    case "startup": self = .startup
    case "unauthorized": self = .unauthorized
    case "insufficient_scope": self = .insufficientScope
    default: self = .unknown
    }
  }
}
