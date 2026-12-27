#if canImport(Observation)
  import FXLog
  import Foundation
  import Observation

  /// What a front end holds of one viewer session: whether the file can be shown, its
  /// last whole reading, and the linked files it has asked for. It takes the session's
  /// frames (`take`) and sends its own through `send` (a `viewer-refresh`, a
  /// `viewer-resource-request`); the views draw from it. The Mac's and the phone's
  /// alike, so it knows no session and no window.
  ///
  /// Every frame it sends carries a tag, so the harness answers this front end alone;
  /// its request ids start with the same prefix, so an answer to another front end's
  /// request (from a harness that sends answers to every watcher) is never taken for
  /// one of its own.
  @MainActor
  @Observable
  public final class ViewerDocument {
    /// Why a linked file couldn't be had.
    public struct ResourceFailure: Error, Equatable, Sendable {
      public var reason: ViewerState
      public var detail: ViewerDetail

      public init(reason: ViewerState, detail: ViewerDetail = ViewerDetail()) {
        self.reason = reason
        self.detail = detail
      }
    }

    public typealias ResourceResult = Result<ViewerResource, ResourceFailure>

    /// Whether the file can be shown, as the last `viewer-state` said; nil until the
    /// first one.
    public private(set) var state: ViewerState?
    /// The state's detail: a sentence, the rule that refused it, the size and the cap.
    public private(set) var detail = ViewerDetail()
    /// The last whole reading, while the state is `ok`.
    public private(set) var file: ViewerFile?
    /// How many new readings it has taken: raised each time `file` is set to one, never by
    /// an echo. A front end redraws on a new count, not on `seq`, which a restarted viewer
    /// begins again at 1.
    public private(set) var reading = 0
    /// Why the session failed or ended, from the harness's side; shown in the state's
    /// place.
    public private(set) var failure: String?

    /// Sends one frame up. Set by the session's owner; nil before it starts.
    @ObservationIgnored public var send: ((ViewerInput) -> Void)?
    /// How long a linked file may take before its request is given up on.
    @ObservationIgnored public var resourceTimeout: Duration = .seconds(20)

    @ObservationIgnored private static let log = Logger(category: "viewer-document")
    @ObservationIgnored private let prefix: String
    @ObservationIgnored private var assembly = ViewerAssembly()
    @ObservationIgnored private var counter = 0
    /// The open requests: who waits for each, by request id.
    @ObservationIgnored private var waiting:
      [String: (path: String, done: [(ResourceResult) -> Void])] = [:]
    /// The linked files of the current reading, by the path the document wrote.
    @ObservationIgnored private var resources: [String: ResourceResult] = [:]
    /// The wiki link answers of the current reading, by target as written. Observed: a
    /// view that reads one redraws when it comes.
    private var wikiAnswers: [String: WikiAnswer] = [:]
    /// The open link requests: who waits for each, by request id.
    @ObservationIgnored private var wikiWaiting:
      [String: (target: String, done: [(WikiAnswer) -> Void])] = [:]

    /// `prefix` starts this front end's tags and request ids; it should differ between
    /// front ends (the default is random).
    public init(prefix: String = "v" + UUID().uuidString.prefix(8).lowercased()) {
      self.prefix = prefix
    }

    /// One frame down.
    public func take(_ event: ViewerEvent) {
      switch event {
      case .state(let state, let detail, _):
        self.state = state
        self.detail = detail
        failure = nil
        if state != .ok {
          file = nil
          forgetResources()
        }
      case .content(let chunk):
        guard let whole = assembly.take(chunk) else { return }
        // A refresh's answer resends the reading held: nothing to redraw.
        if let file, file.seq == whole.seq, file.sha256 == whole.sha256, file.data == whole.data {
          Self.log.debug("viewer-content \(whole.path) seq \(whole.seq): echo, skipped")
          return
        }
        // A new reading: its linked files are asked for afresh.
        forgetResources()
        state = .ok
        file = whole
        reading += 1
        Self.log.debug(
          "viewer-content \(whole.path) seq \(whole.seq), \(whole.data.count) bytes: reading \(reading)")
      case .resource(let chunk):
        guard waiting[chunk.id] != nil else { return }
        guard let whole = assembly.take(chunk) else { return }
        finish(chunk.id, .success(whole))
      case .resourceFailed(let id, let reason, let detail, _):
        guard waiting[id] != nil else { return }
        assembly.drop(resource: id)
        finish(id, .failure(ResourceFailure(reason: reason, detail: detail)))
      case .link(let id, _, let answer, _):
        finishWiki(id, answer)
      case .unknown: break
      }
    }

    /// Asks for the state and the content again: a front end that joined late, or lost
    /// what it had.
    public func refresh() {
      send?(.refresh(tag: nextTag()))
    }

    /// The session failed, or is over: said in the state's place, and every open
    /// request fails.
    public func fail(_ text: String) {
      failure = text
      for id in Array(waiting.keys) {
        finish(id, .failure(ResourceFailure(reason: .error, detail: ViewerDetail(message: text))))
      }
      for id in Array(wikiWaiting.keys) { finishWiki(id, .unanswered, keeping: false) }
    }

    /// The harness refused to take `input` (`message` says why). A link request is
    /// answered `.unanswered` at once and kept for the reading, as an older harness or a
    /// remote host that doesn't know the frame; anything else fails the document.
    public func refused(_ input: ViewerInput, message: String) {
      if case .linkRequest(let id, let target, _) = input {
        Self.log.debug("viewer-link-request \(target) refused: \(message)")
        finishWiki(id, .unanswered)
      } else {
        fail(message)
      }
    }

    /// The answer held for a wiki link's `target` (as written), if it has come.
    /// (Not named `wikiLink`: beside the async `wikiLink(_:)` a call in an async context is
    /// ambiguous.)
    public func wikiAnswer(_ target: String) -> WikiAnswer? {
      wikiAnswers[target]
    }

    /// Which file a wiki link's `target` names: the answer held, else asked for. One
    /// request per target per reading. `done` is called once, perhaps at once; a request
    /// not answered in `resourceTimeout` ends `.unanswered`.
    public func wikiLink(_ target: String, done: @escaping (WikiAnswer) -> Void) {
      if let known = wikiAnswers[target] {
        done(known)
        return
      }
      if let id = wikiWaiting.first(where: { $0.value.target == target && !stale.contains($0.key) })?
        .key
      {
        wikiWaiting[id]?.done.append(done)
        return
      }
      guard let send else {
        done(.unanswered)
        return
      }
      counter += 1
      let id = "\(prefix)-w\(counter)"
      wikiWaiting[id] = (target, [done])
      send(.linkRequest(id: id, target: target, tag: nextTag()))
      let timeout = resourceTimeout
      Task { @MainActor [weak self] in
        try? await Task.sleep(for: timeout)
        guard let self, self.wikiWaiting[id] != nil else { return }
        self.finishWiki(id, .unanswered)
      }
    }

    /// As `wikiLink(_:done:)`, awaited.
    public func wikiLink(_ target: String) async -> WikiAnswer {
      await withCheckedContinuation { continuation in
        wikiLink(target) { continuation.resume(returning: $0) }
      }
    }

    private func finishWiki(_ id: String, _ answer: WikiAnswer, keeping: Bool = true) {
      guard let request = wikiWaiting.removeValue(forKey: id) else { return }
      if keeping, stale.remove(id) == nil { wikiAnswers[request.target] = answer }
      stale.remove(id)
      for done in request.done { done(answer) }
    }

    /// A file the document links to (`path` as the document wrote it, percent-decoded,
    /// relative to the document's folder): from this reading's, else asked for. `done`
    /// is called once, perhaps at once.
    public func resource(_ path: String, done: @escaping (ResourceResult) -> Void) {
      if let known = resources[path] {
        done(known)
        return
      }
      if let id = waiting.first(where: { $0.value.path == path && !stale.contains($0.key) })?.key {
        waiting[id]?.done.append(done)
        return
      }
      guard let send else {
        done(.failure(ResourceFailure(reason: .error)))
        return
      }
      counter += 1
      let id = "\(prefix)-r\(counter)"
      waiting[id] = (path, [done])
      send(.resourceRequest(id: id, path: path, tag: nextTag()))
      let timeout = resourceTimeout
      Task { @MainActor [weak self] in
        try? await Task.sleep(for: timeout)
        guard let self, self.waiting[id] != nil else { return }
        self.assembly.drop(resource: id)
        self.finish(
          id,
          .failure(
            ResourceFailure(
              reason: .error, detail: ViewerDetail(message: "No answer from the viewer"))),
          keeping: false)
      }
    }

    /// As `resource(_:done:)`, awaited; nil when it couldn't be had.
    public func resource(_ path: String) async -> ViewerResource? {
      await withCheckedContinuation { continuation in
        resource(path) { continuation.resume(returning: try? $0.get()) }
      }
    }

    private func nextTag() -> String {
      counter += 1
      return "\(prefix)-\(counter)"
    }

    private func finish(_ id: String, _ result: ResourceResult, keeping: Bool = true) {
      guard let request = waiting.removeValue(forKey: id) else { return }
      if keeping, stale.remove(id) == nil { resources[request.path] = result }
      stale.remove(id)
      for done in request.done { done(result) }
    }

    /// A new reading, or none: the linked files held go. A request still open is
    /// answered when its answer comes (its asker is of the old reading), but not kept.
    private func forgetResources() {
      resources = [:]
      wikiAnswers = [:]
      stale.formUnion(waiting.keys)
      stale.formUnion(wikiWaiting.keys)
    }

    /// Requests made for an earlier reading: answered, never kept.
    @ObservationIgnored private var stale: Set<String> = []
  }
#endif
