import Foundation

/// fx-macroharness's protocol carried over HTTP (its `docs/protocol.md`, "Over the
/// network"): the stream (`GET /v1/stream`) brings everything the harness sends this
/// client except replies, and each request is its own `POST /v1/request?client=ID`,
/// answered in its response. Every call carries the bearer token.
///
/// `run` keeps the stream open: it reads the `client` line first, then hands each line on;
/// on a drop it reopens with `?client=ID` (the harness's grace period keeps this client's
/// sessions for about a minute), backing off while the harness doesn't answer. With
/// `&received=N`, the lines the client has had (fx-macroharness 0.12.0, "Resuming from the
/// log"), the harness resends from there instead of replaying every session. It stops for
/// good on `401` (the token is wrong) or `404` (no harness there).
///
/// A harness that came back somewhere else (another port, a new token) is `retarget`ed: the
/// stream moves to it, as a new client. What the app then re-attaches is `HarnessReattach`'s.
///
/// Foundation only, and it knows nothing of the screen: the same transport serves the phone
/// and a Mac window reaching a far harness. Its words for a failure name "the harness", and
/// the app adds what it can do about it.
public final class HTTPHarnessTransport: HarnessTransport, @unchecked Sendable {
  /// What the stream did, in order with its lines.
  public enum StreamEvent: Equatable, Sendable {
    /// The stream is open, for client `client`; `resumed` false means a new client, which
    /// watches nothing (after a drop longer than the grace period, its sessions are gone;
    /// after a `retarget`, it is another harness). `caughtUp` says how a resumed stream is
    /// caught up (`queued`: only what it missed, its `hello` first; `replay`: the whole
    /// backlog again); nil when the harness doesn't say.
    case opened(client: Int, resumed: Bool, caughtUp: HarnessStreamLine.CaughtUp? = nil)
    /// One line from the stream: `hello`, a broadcast, or a session's traffic.
    case line(String)
    /// The stream ended or couldn't be opened; `run` tries again after a pause (at once,
    /// after a `retarget`).
    case dropped(String)
    /// The harness refused the stream for good; `run` has returned.
    case refused(Refusal)
  }

  public enum Refusal: Equatable, Sendable {
    /// `401`: the token is wrong (the harness shared again with a new one): pair again.
    case unauthorized
    /// `404`: the server there doesn't serve `/v1/stream`, so it isn't a harness.
    case notHarness
  }

  /// Where the harness is, and which target this is (it counts the `retarget`s).
  private struct Target {
    var baseURL: URL
    var token: String
    var generation = 0
  }

  private let session: URLSession
  /// The session for requests that start or join a session: its timeouts sit past `startWait`.
  private let startSession: URLSession
  private let startWait: TimeInterval
  private let requestWait: TimeInterval
  private let lock = NSLock()
  private var target: Target
  private var clientID: Int?
  /// The last `input` sent: each one waits for the one before it to be answered, so
  /// keystrokes reach the harness in the order typed (separate POSTs could overtake).
  private var inputTail: Task<Void, Never>?
  /// The open stream's task, and the back-off pause in progress: a `retarget` ends both.
  private var streamTask: URLSessionTask?
  private var napping: Task<Void, Never>?
  private let firstPause: Duration
  private let longestPause: Duration
  private let sleep: @Sendable (Duration) async -> Void

  /// The pause before reopening a dropped stream, doubling to `maxBackoff`.
  public static let firstBackoff: Duration = .seconds(1)
  public static let maxBackoff: Duration = .seconds(15)
  /// How long the stream may go without a byte: the harness sends a blank line every 15 s.
  public static let streamIdleTimeout: TimeInterval = 45
  /// The harness gives up on a reply after 10 s (`504`), except for a request that starts
  /// or joins a session; a little longer here.
  public static let requestTimeout: TimeInterval = 15
  /// How long a request that starts or joins a session waits: the harness's 10 minutes
  /// (`protocol.md`) and 5 s more.
  public static let startTimeout: TimeInterval = 605
  /// The request types that start or join a session, and so wait `startTimeout`. A copy of
  /// the list in maha's `protocol.md` (023329 puts it in the web gateway section, the
  /// list's home). The two repos and two languages leave no way to share it. A kind added
  /// there is not caught here, only by maha's own test.
  public static let startOrJoinKinds: Set<String> = [
    "start", "attach", "scratch-new", "scratch-note-new",
  ]
  /// Pairing waits this long for an answer before pairing the link as before.
  public static let probeTimeout: TimeInterval = 8

  public convenience init(
    baseURL: URL, token: String, session: URLSession = .shared,
    startTimeout: TimeInterval = HTTPHarnessTransport.startTimeout
  ) {
    self.init(
      baseURL: baseURL, token: token, session: session, firstPause: Self.firstBackoff,
      longestPause: Self.maxBackoff, sleep: { try? await Task.sleep(for: $0) },
      startTimeout: startTimeout)
  }

  /// With the back-off and the way to wait it out given (for tests that mustn't wait).
  init(
    baseURL: URL, token: String, session: URLSession, firstPause: Duration,
    longestPause: Duration, sleep: @escaping @Sendable (Duration) async -> Void,
    startTimeout: TimeInterval = HTTPHarnessTransport.startTimeout,
    requestTimeout: TimeInterval = HTTPHarnessTransport.requestTimeout
  ) {
    self.target = Target(baseURL: baseURL, token: token)
    self.session = session
    // `URLSession.shared` caps a request at 60 s, so a long wait needs a session whose own
    // timeouts are longer. The copy keeps a test stub's `protocolClasses`.
    let configuration = session.configuration
    configuration.timeoutIntervalForRequest = startTimeout + 60
    configuration.timeoutIntervalForResource = startTimeout + 60
    self.startSession = URLSession(configuration: configuration)
    self.startWait = startTimeout
    self.requestWait = requestTimeout
    self.firstPause = firstPause
    self.longestPause = longestPause
    self.sleep = sleep
  }

  /// Where the harness is now (the last `retarget`'s, or the one it was made with).
  public var baseURL: URL { lock.withLock { target.baseURL } }

  /// The client ID the harness gave the open (or last) stream.
  public var client: Int? { lock.withLock { clientID } }

  /// Moves this transport to a harness that came back on another port or with a new token.
  /// What it knew of the old one is let go: the client ID is forgotten (the new harness
  /// doesn't know it), so the stream reopens as a new client (`opened(resumed: false)`),
  /// at once and without a pause. The open stream is cut and a pause in progress ends; a
  /// `run` that had returned (on a `401`) must be started again. The same address and
  /// token again changes nothing.
  public func retarget(baseURL: URL, token: String) {
    lock.withLock {
      guard baseURL != target.baseURL || token != target.token else { return }
      target = Target(baseURL: baseURL, token: token, generation: target.generation + 1)
      clientID = nil
      streamTask?.cancel()
      napping?.cancel()
    }
  }

  // MARK: Requests

  public func send(
    line: String, req: String, answer: @escaping @Sendable (HarnessTransportAnswer) -> Void
  ) {
    let deliver: @Sendable () async -> Void = { [self] in
      switch await post(line) {
      case .success(let (status, data)): answer(Self.answer(status: status, body: data))
      case .failure(let failure): answer(.failed(failure.message))
      }
    }
    let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
    guard object?["type"] as? String == "input" else {
      Task { await deliver() }  // other requests don't wait on each other
      return
    }
    lock.withLock {
      let previous = inputTail
      inputTail = Task {
        await previous?.value
        await deliver()
      }
    }
  }

  /// Returns once every `input` sent so far has been answered (its refusal, if any, has
  /// reached the `HarnessClient` by then): an accepted input gets no reply to wait for.
  public func inputsSettled() async {
    let tail = lock.withLock { inputTail }
    await tail?.value
  }

  /// A call that failed, in words for a person.
  public struct Failure: Error, Equatable, Sendable {
    public let message: String

    public init(message: String) { self.message = message }
  }

  /// `POST /v1/request?client=ID` with `line` as the body: the status and body, or why
  /// there's none. The client and the target are read together, so a request never goes
  /// to a harness with another's client ID.
  private func post(_ line: String) async -> Result<(Int, Data), Failure> {
    let (target, client) = lock.withLock { (self.target, clientID) }
    guard let client else { return .failure(Failure(message: "Not connected to the harness yet.")) }
    var request = URLRequest(url: Self.url(target, "v1/request", client: client))
    request.httpMethod = "POST"
    request.httpBody = Data(line.utf8)
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    let long = Self.startsOrJoins(line)
    request.timeoutInterval = long ? startWait : requestWait
    Self.authorize(&request, target)
    do {
      let (data, response) = try await (long ? startSession : session).data(for: request)
      return .success(((response as? HTTPURLResponse)?.statusCode ?? 0, data))
    } catch {
      return .failure(Failure(message: Self.describe(error)))
    }
  }

  /// Whether a request line starts or joins a session (its `type` is in `startOrJoinKinds`).
  static func startsOrJoins(_ line: String) -> Bool {
    guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
      let type = object["type"] as? String
    else { return false }
    return startOrJoinKinds.contains(type)
  }

  /// A request's HTTP response as the client's answer: `200`'s body is the reply, `204`
  /// an input that went through, anything else a failure in words a person can act on
  /// (with the harness's own `error` message, when the body has one).
  public static func answer(status: Int, body: Data) -> HarnessTransportAnswer {
    let text = String(decoding: body, as: UTF8.self)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    switch status {
    case 200:
      guard let message = HarnessMessage(line: text) else {
        return .failed("The harness's answer didn't make sense — is this app up to date?")
      }
      return .reply(message)
    case 204:
      return .accepted
    default:
      var detail: String?
      if case .error(_, _, let message, _)? = HarnessMessage(line: text) { detail = message }
      return .failed(statusMessage(status, detail: detail))
    }
  }

  /// The words for a refused request.
  public static func statusMessage(_ status: Int, detail: String?) -> String {
    let words =
      switch status {
      case 401: "The harness refused the token — pair with it again."
      case 409: "Not connected to the harness — reconnecting."
      case 503: "The harness dropped this client while the request waited."
      case 504: "The harness didn't answer in time."
      default: "The harness answered HTTP \(status)."
      }
    guard let detail, !detail.isEmpty, status != 401 else { return words }
    return "\(words) (\(detail))"
  }

  // MARK: The stream

  /// Opens the stream and keeps it open until cancelled or refused, handing each event to
  /// `handle` on the reading task, in order. Before reopening for a known client it asks
  /// `received` how many lines the client has taken in
  /// (`HarnessStreamLine.countsTowardsResume`), and resumes from there; nil resumes
  /// without a count, which the harness answers with a replay. A `retarget` ends the
  /// stream with a `dropped` and opens it again at the new target, without a pause.
  public func run(
    received: @escaping @Sendable () async -> Int? = { nil },
    _ handle: @escaping @Sendable (StreamEvent) -> Void
  ) async {
    var backoff = firstPause
    while !Task.isCancelled {
      let opening = lock.withLock { target.generation }
      do {
        let count = client == nil ? nil : await received()
        if Task.isCancelled { return }
        let (bytes, status, generation) = try await openStream(received: count)
        let moved = lock.withLock { () -> Bool in
          if target.generation != generation { return true }
          streamTask = bytes.task
          return false
        }
        if moved {
          bytes.task.cancel()
          handle(.dropped(Self.movedWords))
          backoff = firstPause
          continue
        }
        defer { lock.withLock { streamTask = nil } }
        switch status {
        case 200: break
        case 401:
          handle(.refused(.unauthorized))
          return
        case 404:
          handle(.refused(.notHarness))
          return
        default:
          throw StreamError.status(status)
        }
        var opened = false
        for try await raw in bytes.lines {
          // A blank line every 15 s keeps a quiet stream alive.
          guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
          if opened {
            handle(.line(raw))
          } else if let client = HarnessStreamLine.Client(line: raw) {
            let current = lock.withLock { () -> Bool in
              guard target.generation == generation else { return false }
              clientID = client.id
              return true
            }
            guard current else { break }
            opened = true
            backoff = firstPause
            handle(
              .opened(client: client.id, resumed: client.resumed, caughtUp: client.caughtUp))
          }
        }
        if Task.isCancelled { return }
        if lock.withLock({ target.generation }) != opening {
          handle(.dropped(Self.movedWords))
          backoff = firstPause
          continue
        }
        handle(.dropped("The harness closed the connection."))
      } catch {
        if Task.isCancelled { return }
        if lock.withLock({ target.generation }) != opening {
          handle(.dropped(Self.movedWords))
          backoff = firstPause
          continue
        }
        handle(.dropped(Self.describe(error)))
      }
      await pause(backoff, generation: opening)
      backoff = min(backoff * 2, longestPause)
    }
  }

  private static let movedWords = "Moved to another harness."

  /// Waits out `duration`, unless a `retarget` (or a cancel) ends it sooner.
  private func pause(_ duration: Duration, generation: Int) async {
    let nap = Task { [sleep] in await sleep(duration) }
    lock.withLock {
      if target.generation != generation { nap.cancel() }
      napping = nap
    }
    await withTaskCancellationHandler {
      await nap.value
    } onCancel: {
      nap.cancel()
    }
    lock.withLock { napping = nil }
  }

  /// `GET /v1/stream`, naming the client this transport last had, if any, and how many
  /// of its lines it has had. Also the target it was opened at.
  private func openStream(
    received: Int? = nil, timeout: TimeInterval = HTTPHarnessTransport.streamIdleTimeout
  ) async throws -> (URLSession.AsyncBytes, Int, Int) {
    let (target, client) = lock.withLock { (self.target, clientID) }
    var request = URLRequest(
      url: Self.url(target, "v1/stream", client: client, received: received))
    request.timeoutInterval = timeout
    Self.authorize(&request, target)
    let (bytes, response) = try await session.bytes(for: request)
    return (bytes, (response as? HTTPURLResponse)?.statusCode ?? 0, target.generation)
  }

  /// Leaves cleanly (`DELETE /v1/stream`): the harness detaches this client from every
  /// session at once, rather than after the grace period. Best effort.
  public func leave() async {
    let (target, client) = lock.withLock { (self.target, clientID) }
    guard let client else { return }
    var request = URLRequest(url: Self.url(target, "v1/stream", client: client))
    request.httpMethod = "DELETE"
    request.timeoutInterval = 5
    Self.authorize(&request, target)
    _ = try? await session.data(for: request)
    lock.withLock { clientID = nil }
  }

  // MARK: Probing

  /// What the server a pairing link names turned out to be.
  public enum ProbeResult: Equatable, Sendable {
    /// A harness: it opened a stream (which the probe then left).
    case harness
    /// Something that doesn't serve `/v1/stream`: not a harness.
    case notHarness
    /// A harness that refused the token.
    case unauthorized
    /// No answer, or one that didn't say.
    case unknown(String)
  }

  /// Asks the server at `baseURL` whether it is a harness: the harness answers
  /// `GET /v1/stream`, so a link to anything else (or a mistyped port) is told apart
  /// before it's saved. A harness's stream is read up to
  /// its `client` line, then left (`DELETE`), so the probe leaves no client behind.
  public static func probe(
    baseURL: URL, token: String, session: URLSession = .shared
  ) async -> ProbeResult {
    let transport = HTTPHarnessTransport(baseURL: baseURL, token: token, session: session)
    do {
      let (bytes, status, _) = try await transport.openStream(timeout: probeTimeout)
      defer { bytes.task.cancel() }
      switch status {
      case 200: break
      case 401: return .unauthorized
      case 404: return .notHarness
      default: return .unknown(StreamError.status(status).localizedDescription)
      }
      for try await raw in bytes.lines {
        guard let client = HarnessStreamLine.Client(line: raw) else { continue }
        transport.lock.withLock { transport.clientID = client.id }
        await transport.leave()
        return .harness
      }
      return .unknown("The harness's answer didn't make sense.")
    } catch {
      return .unknown(describe(error))
    }
  }

  // MARK: One request

  /// A `HarnessClient` of its own for one errand, for an app woken in the background (a
  /// notification's Approve or Deny) or run by an intent: opens a stream (requests need
  /// one), runs `body` with a client over this transport (its replies come as the
  /// responses, so the stream's lines are not read), leaves, and gives what `body` gave,
  /// or the words for why the stream didn't open. The stream is opened with `timeout`, so
  /// the whole stays within what iOS gives.
  public static func once<Answer: Sendable>(
    baseURL: URL, token: String, session: URLSession = .shared,
    timeout: TimeInterval = probeTimeout,
    _ body: (HarnessClient, HTTPHarnessTransport) async -> Answer
  ) async -> Result<Answer, Failure> {
    let transport = HTTPHarnessTransport(baseURL: baseURL, token: token, session: session)
    do {
      let (bytes, status, _) = try await transport.openStream(timeout: timeout)
      defer { bytes.task.cancel() }
      guard status == 200 else {
        return .failure(Failure(message: statusMessage(status, detail: nil)))
      }
      for try await raw in bytes.lines {
        guard let client = HarnessStreamLine.Client(line: raw) else { continue }
        transport.lock.withLock { transport.clientID = client.id }
        let result = await body(HarnessClient(transport: transport) { _ in }, transport)
        await transport.leave()
        return .success(result)
      }
      return .failure(Failure(message: "The harness's answer didn't make sense."))
    } catch {
      return .failure(Failure(message: describe(error)))
    }
  }

  // MARK: Helpers

  private static func url(_ target: Target, _ path: String, client: Int?, received: Int? = nil)
    -> URL
  {
    var components = URLComponents(
      url: target.baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
    var items: [URLQueryItem] = []
    if let client { items.append(URLQueryItem(name: "client", value: String(client))) }
    if client != nil, let received {
      items.append(URLQueryItem(name: "received", value: String(received)))
    }
    components.queryItems = items.isEmpty ? nil : items
    return components.url!
  }

  private static func authorize(_ request: inout URLRequest, _ target: Target) {
    request.setValue("Bearer \(target.token)", forHTTPHeaderField: "Authorization")
  }

  enum StreamError: Error, LocalizedError {
    case status(Int)

    var errorDescription: String? {
      switch self {
      case .status(let code): "The harness answered HTTP \(code)."
      }
    }
  }

  /// The words for a failed call, in terms a person can act on. Never the token.
  public static func describe(_ error: any Error) -> String {
    if let url = error as? URLError {
      switch url.code {
      case .timedOut: return "The harness didn't answer in time."
      case .cannotFindHost, .dnsLookupFailed:
        return "Can't find \(url.failingURL?.host ?? "the harness")."
      case .cannotConnectToHost:
        return "Nothing is listening there — is the harness still shared?"
      case .networkConnectionLost: return "The connection to the harness dropped."
      case .notConnectedToInternet:
        return "No network — or Local Network access is off (Settings › Privacy)."
      default: break
      }
    }
    return error.localizedDescription
  }
}
