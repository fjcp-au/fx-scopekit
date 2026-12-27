import Foundation

/// How a re-attach after a new client went: which of the sessions the app held it watches
/// again, which the new harness doesn't list, and which it listed but refused.
public struct HarnessReattachment: Equatable, Sendable {
  /// Watched again (a session the harness kept for this client counts: it was
  /// "already attached").
  public var attached: [HarnessSessionID] = []
  /// Not there any more: the new harness doesn't list it, or lists another session under
  /// that id (`HarnessFirstList.confirms`). What the app keeps by this id is no longer good.
  public var gone: [HarnessSessionID] = []
  /// Listed and still there, but the attach was refused; the harness's words.
  public var refused: [HarnessSessionID: String] = [:]

  public init(
    attached: [HarnessSessionID] = [], gone: [HarnessSessionID] = [],
    refused: [HarnessSessionID: String] = [:]
  ) {
    self.attached = attached
    self.gone = gone
    self.refused = refused
  }
}

/// Putting a client's watches back after a harness that didn't know it: a stream that
/// opens with `resumed: false` is a new client, with no sessions, and after a harness
/// restart (or a `retarget`) the session ids it held may name other sessions or none.
///
/// The app feeds `HarnessSessionRegistry.streamOpened(resumed:)` as it opens, awaits the
/// outcome of the `list` it asks for, and hands that outcome and the sessions it was
/// watching (the ones on screen, say) here: the first list confirms or refuses each, and
/// the confirmed are attached again, in the order given. What it keeps by session id (a
/// watch, a transcript) is the app's to keep or let go, by the result.
public enum HarnessReattach {
  /// Which of `held` the new harness's first `list` confirms (it names the same session
  /// as before), and which it doesn't. A session this client started since the stream
  /// opened is the new harness's own, already watched: it is in neither. Each id once, in
  /// the order given.
  public static func plan(
    held: [HarnessSessionID], first: HarnessFirstList
  ) -> (stay: [HarnessSessionID], gone: [HarnessSessionID]) {
    var seen: Set<HarnessSessionID> = []
    var stay: [HarnessSessionID] = []
    var gone: [HarnessSessionID] = []
    for session in held where seen.insert(session).inserted {
      if first.startedSince.contains(session) { continue }
      if first.confirms(session) { stay.append(session) } else { gone.append(session) }
    }
    return (stay, gone)
  }

  /// Attaches again what `held` has that the list `outcome` confirms. Nothing happens when
  /// `outcome` settled no first list (the list failed, or the client was resumed, which
  /// kept its sessions): the result is empty. Returns once every attach is answered.
  public static func attach(
    held: [HarnessSessionID], after outcome: HarnessListOutcome, with client: HarnessClient
  ) async -> HarnessReattachment {
    guard outcome.listed, let first = outcome.first else { return HarnessReattachment() }
    let (stay, gone) = plan(held: held, first: first)
    var result = HarnessReattachment(gone: gone)
    for session in stay {
      switch await client.attachSession(session) {
      case .success:
        result.attached.append(session)
      case .failure(let failure):
        // Already watching it (a resumed client the harness kept) is no failure. The harness
        // gives no reason code for this refusal, only its words, "already attached to
        // <session>" (fx-macroharness refuses an `attach` from a watcher; both apps match
        // the same prefix). Match a code here if the harness ever adds one.
        if failure.message.hasPrefix("already attached") {
          result.attached.append(session)
        } else {
          result.refused[session] = failure.message
        }
      }
    }
    return result
  }
}
