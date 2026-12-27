import Foundation

extension HarnessClient {
  /// Every microspace the harness holds (`microspaces`): a macrospace's, or an anonymous
  /// harness's folders. A refusal comes back as a failure with the harness's text.
  public func microspaces() async -> Result<[HarnessMicrospace], HarnessCallFailure> {
    switch await request(.microspaces) {
    case .microspaces(_, let items): return .success(items)
    case .error(_, _, let message, let reason):
      return .failure(HarnessCallFailure(message: message, reason: reason))
    default:
      return .failure(HarnessCallFailure(message: "unexpected answer to microspaces"))
    }
  }
}

#if canImport(Observation)
  import Observation

  /// The microspaces of the harness as a front end holds them (code split D, piece 5): the
  /// last list it was given, kept up by `microspaces-changed` (an anonymous harness's) and
  /// asked for again with `refresh()`.
  ///
  /// - **A stale reply is dropped:** a `microspaces-changed` that arrives while a `refresh()`
  ///   is out is newer than its reply, so the reply is not taken; nor is one from before the
  ///   window changed kind (`setAnonymous`), nor one that a later `refresh()` has overtaken.
  /// - **A failure keeps the last list.**
  /// - **A change of kind empties the list:** the other kind's locations would be wrong.
  @MainActor
  @Observable
  public final class HarnessFolderList {
    /// The microspaces, in the harness's order; nil until a list comes. An empty one is `[]`.
    public private(set) var items: [HarnessMicrospace]?
    /// The harness is an anonymous one's (its `hello`'s `anonymous`).
    public private(set) var anonymous = false

    @ObservationIgnored private let client: @MainActor () -> HarnessClient?
    /// Bumped for each request sent: only the latest one's reply is taken.
    @ObservationIgnored private var asked = 0
    /// Bumped for each `microspaces-changed`: a reply sent before one is older than it.
    @ObservationIgnored private var changes = 0

    /// `client` says which harness client to ask each time.
    public init(client: @escaping @MainActor () -> HarnessClient?) {
      self.client = client
    }

    /// Asks for the list, and takes the reply unless it is stale (see the type). Returns
    /// whether the list was replaced.
    @discardableResult
    public func refresh() async -> Bool {
      guard let client = client() else { return false }
      asked += 1
      let mine = asked
      let changesBefore = changes
      let wasAnonymous = anonymous
      let result = await client.microspaces()
      guard mine == asked, changes == changesBefore, anonymous == wasAnonymous,
        case .success(let list) = result
      else { return false }
      items = list
      return true
    }

    /// Takes a `microspaces-changed`: its items are every microspace now. Returns whether
    /// `message` was one.
    @discardableResult
    public func receive(_ message: HarnessMessage) -> Bool {
      guard case .microspacesChanged(let list) = message else { return false }
      changes += 1
      items = list
      return true
    }

    /// The `hello` says whether this harness is anonymous. A different answer empties the
    /// list, and makes any reply still out stale.
    public func setAnonymous(_ anonymous: Bool) {
      guard self.anonymous != anonymous else { return }
      self.anonymous = anonymous
      items = nil
    }

    /// Forgets the list, and drops any reply still out.
    public func clear() {
      asked += 1
      items = nil
    }
  }
#endif
