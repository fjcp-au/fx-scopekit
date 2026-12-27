import Foundation

// The typed calls an app made with a raw line (code split D, piece 6): `list`, the push
// requests and `focus`. Each sends one request through `HarnessClient.request` and maps
// the reply, with the harness's refusal (or a failed or gone transport) as a failure, so
// the app keeps no raw-line path and no `req` matching.

extension HarnessClient {
  /// Every session the harness runs, with its summary (`list`). The reply races the
  /// broadcasts that came while it was out: what to lay over it is the caller's.
  public func sessions() async -> Result<[HarnessSessionInfo], HarnessCallFailure> {
    switch await request(.list) {
    case .sessions(_, let sessions): return .success(sessions)
    case .error(_, _, let message, let reason):
      return .failure(HarnessCallFailure(message: message, reason: reason))
    default: return .failure(HarnessCallFailure(message: "unexpected answer to list"))
    }
  }

  /// Registers this phone's device `token` for pushes (`push-register`); `environment` is
  /// `sandbox` or `production`, the APNs the token is for. `features` (6.32.0) say what this
  /// phone can show, e.g. `HarnessPushFeature.endedAlert`; the harness sends a quiet alert in
  /// place of the background end push only to a phone that registered it. Send it on every
  /// connect, as the token is.
  public func pushRegister(
    token: String, environment: String, features: [String] = []
  ) async -> Result<Void, HarnessCallFailure> {
    switch await request(
      .pushRegister(token: token, environment: environment, features: features))
    {
    case .pushRegistered: return .success(())
    case .error(_, _, let message, let reason):
      return .failure(HarnessCallFailure(message: message, reason: reason))
    default: return .failure(HarnessCallFailure(message: "unexpected answer to push-register"))
    }
  }

  /// The phone forgets this harness: no more pushes to `token` (`push-unregister`).
  public func pushUnregister(token: String) async -> Result<Void, HarnessCallFailure> {
    switch await request(.pushUnregister(token: token)) {
    case .pushUnregistered: return .success(())
    case .error(_, _, let message, let reason):
      return .failure(HarnessCallFailure(message: message, reason: reason))
    default: return .failure(HarnessCallFailure(message: "unexpected answer to push-unregister"))
    }
  }

  /// Says which session is on screen, or none (`focus`), so the harness can hold back a
  /// push for what the phone is showing.
  public func focus(session: HarnessSessionID?) async -> Result<Void, HarnessCallFailure> {
    switch await request(.focus(session: session)) {
    case .focused: return .success(())
    case .error(_, _, let message, let reason):
      return .failure(HarnessCallFailure(message: message, reason: reason))
    default: return .failure(HarnessCallFailure(message: "unexpected answer to focus"))
    }
  }
}

/// The lines of an HTTP stream (`GET /v1/stream`) that frame it rather than carry a
/// message: what a transport reads before it hands a line to `HarnessClient.receive(line:)`.
public enum HarnessStreamLine {
  /// How a resumed stream was caught up (`caught_up` on the `client` line): the harness sent
  /// only the lines the client missed (`queued`, its `hello` first), or sent the whole
  /// backlog again (`replay`).
  public enum CaughtUp: Equatable, Sendable {
    case queued
    case replay
    /// A word this version doesn't know.
    case other(String)

    init(wire: String) {
      switch wire {
      case "queued": self = .queued
      case "replay": self = .replay
      default: self = .other(wire)
      }
    }
  }

  /// The stream's first line, `{"type":"client","client":7,"resumed":false}`: the client's
  /// id, and whether it is the same client as the one this transport last had. A resumed
  /// stream may also say how it was caught up (`"caught_up":"queued"`).
  public struct Client: Equatable, Sendable {
    public var id: Int
    public var resumed: Bool
    /// Nil when the line has no `caught_up` (a new client, or an older harness).
    public var caughtUp: CaughtUp?

    public init(id: Int, resumed: Bool, caughtUp: CaughtUp? = nil) {
      self.id = id
      self.resumed = resumed
      self.caughtUp = caughtUp
    }

    /// Nil for any other line, or a `client` line with no id.
    public init?(line: String) {
      guard
        let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
        object["type"] as? String == "client", let id = object["client"] as? Int
      else { return nil }
      self.init(
        id: id, resumed: object["resumed"] as? Bool ?? false,
        caughtUp: (object["caught_up"] as? String).map(CaughtUp.init(wire:)))
    }
  }

  /// Whether a stream line (after the `client` line, never blank) counts towards the
  /// `received` a resumed stream names: every one but the harness's `hello` and `output-ticks`
  /// (neither is numbered). Only a line that may be one of them is parsed (a session event's
  /// payload may be MICA's own `hello`, or contain the text `output-ticks`, and counts).
  public static func countsTowardsResume(_ line: String) -> Bool {
    guard line.contains(#""hello""#) || line.contains(#""output-ticks""#) else { return true }
    let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
    let type = object?["type"] as? String
    return type != "hello" && type != "output-ticks"
  }
}
