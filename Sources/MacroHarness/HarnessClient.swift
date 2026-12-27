import Foundation

/// One connection to a harness, over a `HarnessTransport` (`HarnessProcess`'s stdio on
/// the Mac; HTTP from the phone): it numbers requests, matches each reply to its request
/// (by `req` on the stream, or as the transport's answer), and hands everything else
/// (broadcasts and session traffic) to `deliver`, in order. The transport feeds it the
/// stream's lines with `receive(line:)` and says when it has gone with
/// `transportClosed()`.
///
/// Callbacks run on whatever thread `receive` is called on (the transport's reader);
/// the caller hops to wherever it lives, keeping the order.
public final class HarnessClient: @unchecked Sendable {
  /// The protocol version this client speaks; a `hello` with another is refused.
  public static let protocolVersion = 1

  /// How many recent inputs are remembered for a refusal: an accepted `input` gets no
  /// reply, so its entry can only age out.
  public static let rememberedInputs = 64

  public typealias Reply = @Sendable (HarnessMessage) -> Void
  public typealias Refusal = @Sendable (String) -> Void

  private let transport: any HarnessTransport
  private let deliver: @Sendable (HarnessMessage) -> Void
  private let lock = NSLock()
  private var nextReq = 1
  private var replies: [String: Reply] = [:]
  private var unreached: [String: Refusal] = [:]
  private var refusals: [String: Refusal] = [:]
  private var refusalOrder: [String] = []
  private var closed = false
  private var _hello: HarnessMessage?
  private var _helloInfo: HarnessHelloInfo?
  private var _navTree = NavTreeStore()
  private var _navTreeHandler: (@Sendable (NavTreeMessage) -> Void)?
  private var _openLevels: Set<String> = []
  private var _showsHidden = false

  /// `transport` carries the requests; `deliver` gets every message that isn't a reply
  /// to a request sent with a `reply` handler.
  public init(
    transport: any HarnessTransport,
    deliver: @escaping @Sendable (HarnessMessage) -> Void
  ) {
    self.transport = transport
    self.deliver = deliver
  }

  /// A client over a stream: `write` sends one line (without its newline) to the
  /// harness, and the replies come back through `receive(line:)`.
  public convenience init(
    write: @escaping @Sendable (String) -> Void,
    deliver: @escaping @Sendable (HarnessMessage) -> Void
  ) {
    self.init(transport: HarnessLineWriter(write: write), deliver: deliver)
  }

  /// The harness's `hello`, once it has arrived.
  public var hello: HarnessMessage? { lock.withLock { _hello } }

  /// The macrospace root the harness announced, once it has.
  public var root: String? {
    if case .hello(_, _, _, let root, _) = hello { root } else { nil }
  }

  /// This client's own id, as the harness's `hello` gave it (fx-macroharness 0.7.0): a
  /// terminal summary's `controller` is this one when the size is ours to set.
  public var clientID: Int? {
    if case .hello(_, _, _, _, let client) = hello { client } else { nil }
  }

  /// The `hello`'s `host` and `anonymous`, once it has arrived through `receive(line:)`.
  public var helloInfo: HarnessHelloInfo? { lock.withLock { _helloInfo } }

  /// The navigation tree so far, built from the `nav-root` and `nav-microspace` lines that
  /// came through `receive(line:)`.
  public var navTree: NavTreeStore { lock.withLock { _navTree } }

  /// Whether the hub's `hello` lists `nav-levels` (see `HarnessFeature.navLevels`).
  public var canOpenLevels: Bool { offers(feature: HarnessFeature.navLevels) }

  /// Opens the rows `keys` (`nav-open`): the hub answers each with a `nav-level`. The keys are
  /// kept, and sent again after a new `hello`. Nothing is sent when the hub doesn't offer it.
  public func openLevels(_ keys: [String]) {
    lock.withLock { _openLevels.formUnion(keys) }
    if canOpenLevels, !keys.isEmpty { send(.navOpen(keys: keys)) }
  }

  /// Closes the rows `keys` (`nav-close`) and drops their held levels. Not answered.
  public func closeLevels(_ keys: [String]) {
    lock.withLock {
      _openLevels.subtract(keys)
      _navTree.forgetLevels(keys)
    }
    if canOpenLevels, !keys.isEmpty { send(.navClose(keys: keys)) }
  }

  /// Whether this client shows hidden files (`nav-hidden`); the hub re-sends each open level.
  /// The choice is sent again after a new `hello`.
  public func showHidden(_ show: Bool) {
    lock.withLock { _showsHidden = show }
    if canOpenLevels { send(.navHidden(show: show)) }
  }

  /// After a new `hello` (the hub forgot this client's open set): the hidden choice, then
  /// the open keys.
  func resendLevels(_ info: HarnessHelloInfo) {
    guard info.features.contains(HarnessFeature.navLevels) else { return }
    let (hidden, keys) = lock.withLock { (_showsHidden, _openLevels.sorted()) }
    if hidden { send(.navHidden(show: true)) }
    if !keys.isEmpty { send(.navOpen(keys: keys)) }
  }

  /// Called, on the transport's thread and in order, with each `nav-root` and `nav-microspace`
  /// (also delivered as `.unknown`, which an app ignores), after `navTree` has taken it.
  public var onNavTree: (@Sendable (NavTreeMessage) -> Void)? {
    get { lock.withLock { _navTreeHandler } }
    set { lock.withLock { _navTreeHandler = newValue } }
  }

  /// Whether the hub's `hello` listed `feature` (hub 1.103.0's `features`); false before
  /// the `hello`, and for a hub that lists none.
  public func offers(feature: String) -> Bool { helloInfo?.features.contains(feature) ?? false }

  /// Sends `request`. A `reply` handler gets its reply (an `error` included) instead of
  /// `deliver`; once the transport has gone, it gets an `error` at once. Returns the
  /// request's `req`. Not public: an app awaits a reply with `request(_:)`, or makes one of the typed calls
  /// built on it.
  @discardableResult
  func send(_ request: HarnessRequest, reply: Reply? = nil) -> String {
    send(request, reply: reply, unreached: nil)
  }

  /// As `send(_:reply:)`, but a request that never reached the harness (the transport
  /// failed, or has gone) calls `unreached` with the reason, and not `reply`: a harness's
  /// own refusal still comes to `reply`, so a caller can tell a refusal, which is final,
  /// from a connection that failed, which it may try again elsewhere.
  @discardableResult
  func send(
    _ request: HarnessRequest, reply: Reply?, unreached: Refusal?
  ) -> String {
    let (req, isClosed) = lock.withLock {
      let req = "c\(nextReq)"
      nextReq += 1
      if let reply, !closed {
        replies[req] = reply
        if let unreached { self.unreached[req] = unreached }
      }
      return (req, closed)
    }
    if isClosed {
      if let unreached {
        unreached(Self.goneMessage)
      } else {
        reply?(.error(req: req, session: request.session, message: Self.goneMessage))
      }
      return req
    }
    transmit(request, req: req)
    return req
  }

  /// Sends a session's `input`. `refused` gets the harness's message if it refuses it
  /// (a gate already answered, say): an accepted input gets no reply at all.
  @discardableResult
  public func sendInput(
    session: HarnessSessionID, payload: String, refused: Refusal? = nil
  ) -> String {
    let (req, isClosed) = lock.withLock {
      let req = "c\(nextReq)"
      nextReq += 1
      if let refused, !closed {
        refusals[req] = refused
        refusalOrder.append(req)
        if refusalOrder.count > Self.rememberedInputs {
          refusals.removeValue(forKey: refusalOrder.removeFirst())
        }
      }
      return (req, closed)
    }
    if isClosed {
      refused?(Self.goneMessage)
      return req
    }
    transmit(.input(session: session, payload: payload), req: req)
    return req
  }

  private func transmit(_ request: HarnessRequest, req: String) {
    let session = request.session
    transport.send(line: request.wireLine(req: req), req: req) { [weak self] answer in
      self?.answered(req, session: session, answer)
    }
  }

  /// The transport's answer to the request `req`: its reply goes to that request's
  /// handler (or refusal) whatever `req` the line itself carries.
  private func answered(_ req: String, session: HarnessSessionID?, _ answer: HarnessTransportAnswer) {
    let message: HarnessMessage
    switch answer {
    case .reply(let reply): message = reply
    case .failed(let text):
      let notReached = lock.withLock { () -> Refusal? in
        guard let notReached = unreached.removeValue(forKey: req) else { return nil }
        replies.removeValue(forKey: req)
        return notReached
      }
      if let notReached {
        notReached(text)
        return
      }
      message = .error(req: req, session: session, message: text)
    case .accepted:
      lock.withLock {
        refusals.removeValue(forKey: req)
        refusalOrder.removeAll { $0 == req }
      }
      return
    }
    let (handler, refusal) = lock.withLock {
      let handler = replies.removeValue(forKey: req)
      unreached.removeValue(forKey: req)
      let refusal = refusals.removeValue(forKey: req)
      if refusal != nil { refusalOrder.removeAll { $0 == req } }
      return (handler, refusal)
    }
    if let handler {
      handler(message)
    } else if case .error(_, _, let text, _) = message, let refusal {
      refusal(text)
    } else {
      deliver(message)
    }
  }

  /// Sends `request` and waits for its reply.
  public func request(_ request: HarnessRequest) async -> HarnessMessage {
    await withCheckedContinuation { continuation in
      send(request) { continuation.resume(returning: $0) }
    }
  }

  /// One line from the transport. A line that isn't protocol is dropped (the harness's
  /// stdout carries nothing else).
  public func receive(line: String) {
    guard let message = HarnessMessage(line: line) else { return }
    if case .hello = message, let info = HarnessHelloInfo(line: line) {
      lock.withLock { if _helloInfo == nil { _helloInfo = info } }
      resendLevels(info)
    }
    if case .unknown(let type) = message,
      type == "nav-root" || type == "nav-microspace" || type == "nav-level",
      let nav = NavTreeMessage(line: line)
    {
      let handler = lock.withLock {
        _navTree.apply(nav)
        if case .level(let level) = nav, level.missing { _openLevels.remove(level.key) }
        return _navTreeHandler
      }
      handler?(nav)
    }
    receive(message)
  }

  /// One decoded message from the transport.
  public func receive(_ message: HarnessMessage) {
    let handler: Reply?
    let refusal: Refusal?
    (handler, refusal) = lock.withLock {
      if case .hello = message, _hello == nil { _hello = message }
      guard let req = message.req else { return (nil, nil) }
      if let reply = replies.removeValue(forKey: req) {
        unreached.removeValue(forKey: req)
        return (reply, nil)
      }
      if case .error = message, let refused = refusals.removeValue(forKey: req) {
        refusalOrder.removeAll { $0 == req }
        return (nil, refused)
      }
      return (nil, nil)
    }
    if let handler {
      handler(message)
    } else if let refusal, case .error(_, _, let text, _) = message {
      refusal(text)
    } else {
      deliver(message)
    }
  }

  /// The transport has gone (the harness exited, the connection dropped): every request
  /// still waiting gets an `error`, and later ones fail at once.
  public func transportClosed() {
    let (waiting, notReached) = lock.withLock {
      closed = true
      defer {
        replies = [:]
        unreached = [:]
        refusals = [:]
        refusalOrder = []
      }
      return (replies, unreached)
    }
    for (req, reply) in waiting.sorted(by: { $0.key < $1.key }) {
      if let notReached = notReached[req] {
        notReached(Self.goneMessage)
      } else {
        reply(.error(req: req, session: nil, message: Self.goneMessage))
      }
    }
  }

  /// Whether `hello` names a protocol this client speaks.
  public static func speaks(_ hello: HarnessMessage) -> Bool {
    if case .hello(let version, _, _, _, _) = hello { version == protocolVersion } else { false }
  }

  /// The error a request gets once the harness has gone.
  public static let goneMessage = "the harness has gone"
}
