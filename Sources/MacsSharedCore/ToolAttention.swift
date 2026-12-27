import Foundation

/// A tool call's attention: how urgently the row should ask to be seen. The wire
/// concept rides the transcript's `tool-banner` on the protocol (the Mac's
/// `MicroProtocol.MicaAttention` is a typealias of this type) and the phone's
/// `RemoteEntry.attention` (a string there, decoded through this).
public enum ToolAttention: String, Codable, Equatable, Sendable {
  /// A sandboxed call.
  case plain
  /// Unsandboxed or gated: stop and look.
  case stop
  /// An ungated unsandboxed runner: noted, not alarming.
  case warn
}
