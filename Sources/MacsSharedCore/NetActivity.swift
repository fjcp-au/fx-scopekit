import Foundation

/// One session-proxy report, as MICA's `net` field carries it on a `notice` and an
/// `activity-event`, and on the recorded notice (fx-microharness `docs/protocol.md`,
/// "Network reports: the `net` field"; b35f239). Pure, for the Mac and the phone.
public struct NetReport: Equatable, Hashable, Sendable {
  public enum Verdict: Equatable, Hashable, Sendable {
    case allowed, denied, fatal
    /// A value this build doesn't know: read as a proxy message.
    case other(String)

    /// A non-fatal proxy failure mid-session (fx-microprotocol 1.109.0): `host` and
    /// `port` only when known. Kept as `other("warning")`, so a `switch` over the cases
    /// above still compiles; match it with `case .warning`.
    public static let warning = Verdict.other("warning")

    /// A request no rule allows, let through and reported (fx-microprotocol 7.6.0: an
    /// unlisted web read). Kept as `other("reported")`, as `warning` is.
    public static let reported = Verdict.other("reported")

    public init(_ wire: String) {
      switch wire {
      case "allowed": self = .allowed
      case "denied": self = .denied
      case "fatal": self = .fatal
      default: self = .other(wire)
      }
    }
  }

  /// The tool call that made the request; nil outside any call (a core's own traffic,
  /// a `$` run).
  public var call: String?
  public var verdict: Verdict
  /// The endpoint; nil on a `fatal`.
  public var host: String?
  public var port: Int?
  /// An unsandboxed child's request.
  public var unsandboxed: Bool
  /// On a denial no allow matched: the rule that would allow it, an inline TOML table
  /// for a `[toolbox] rules` list.
  public var rule: String?
  public var reason: String?
  /// On a count line (`… × N`): the run's total, its first report included.
  public var count: Int?

  public init(
    call: String? = nil, verdict: Verdict, host: String? = nil, port: Int? = nil,
    unsandboxed: Bool = false, rule: String? = nil, reason: String? = nil, count: Int? = nil
  ) {
    self.call = call
    self.verdict = verdict
    self.host = host
    self.port = port
    self.unsandboxed = unsandboxed
    self.rule = rule
    self.reason = reason
    self.count = count
  }

  /// The report a decoded JSON object holds; nil without a string `verdict`. Empty
  /// strings read as absent.
  public init?(object: [String: Any]) {
    guard let verdict = object["verdict"] as? String else { return nil }
    func string(_ key: String) -> String? {
      (object[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }
    func int(_ key: String) -> Int? { object[key] as? Int }
    self.init(
      call: string("call"), verdict: Verdict(verdict), host: string("host"), port: int("port"),
      unsandboxed: (object["unsandboxed"] as? Bool) ?? false, rule: string("rule"),
      reason: string("reason"), count: int("count"))
  }

  /// `api.github.com`, with the port only when it isn't 443.
  public var shortHost: String {
    guard let host else { return "?" }
    guard let port, port != 443 else { return host }
    return "\(host):\(port)"
  }

  /// A web-read cap's words for a refusal, after "Web read": `read-cap` and `read-cap-again`
  /// (the hourly limit), `send-cap` (cut off at 4 KB sent); nil for any other reason.
  public var webReadCapWords: String? {
    switch reason {
    case "send-cap"?: return "cut off at 4 KB sent: \(endpoint)"
    case "read-cap"?, "read-cap-again"?:
      return "refused, past the hourly limit: \(endpoint)"
    default: return nil
    }
  }

  /// An unlisted web read, let through and reported (`verdict` `reported`).
  public var webReadReportedWords: String {
    "not on the allow list: \(endpoint)"
  }

  /// `github.com:443`.
  public var endpoint: String {
    guard let host else { return "?" }
    return port.map { "\(host):\($0)" } ?? host
  }

  /// The same report, but for its count: what a count line folds into.
  func sameReport(as other: NetReport) -> Bool {
    var a = self
    var b = other
    a.count = nil
    b.count = nil
    return a == b
  }
}

/// One tool call's network reports, shown on its row (backlog
/// `20261111051852-network-activity-display`, the user's go of 12 Nov): one quiet line
/// naming the hosts it reached, expanding to every report; each refusal as its own short
/// warning. (The warning once had a Copy Rule button; the apps dropped it, macs 1.192.0, but
/// the report still carries the rule, and the public members that served the button stay, so
/// an app pinned to an earlier release builds unchanged.)
public struct CallNetwork: Equatable, Hashable, Sendable {
  /// One report and how many times it came in a row (a count line's total).
  public struct Run: Equatable, Hashable, Sendable {
    public var report: NetReport
    public var total: Int
  }

  public private(set) var runs: [Run] = []

  public init(_ reports: [NetReport] = []) {
    for report in reports { add(report) }
  }

  /// Adds a report as it came. A count line is its run's total, the first report
  /// included, so it replaces the run's count rather than adding to it.
  public mutating func add(_ report: NetReport) {
    if let count = report.count, let last = runs.indices.last,
      runs[last].report.sameReport(as: report)
    {
      runs[last].total = max(runs[last].total, count)
      return
    }
    var first = report
    let total = report.count ?? 1
    first.count = nil
    runs.append(Run(report: first, total: total))
  }

  public var isEmpty: Bool { runs.isEmpty }

  /// The hosts reached, in order of first use, each with its total.
  public var allowedHosts: [(host: String, total: Int)] {
    var order: [String] = []
    var totals: [String: Int] = [:]
    for run in runs where run.report.verdict == .allowed {
      let host = run.report.shortHost
      if totals[host] == nil { order.append(host) }
      totals[host, default: 0] += run.total
    }
    return order.map { ($0, totals[$0]!) }
  }

  /// The row's quiet line: `Network: api.github.com × 7, uploads.github.com`; nil when
  /// the call reached nothing (its refusals have lines of their own).
  public var summary: String? {
    let hosts = allowedHosts
    guard !hosts.isEmpty else { return nil }
    return "Network: "
      + hosts.map { $0.total > 1 ? "\($0.host) × \($0.total)" : $0.host }.joined(separator: ", ")
  }

  /// A refusal or a proxy failure, drawn as a warning under the row.
  public struct Problem: Equatable, Hashable, Sendable {
    public var text: String
    /// The rule the report gave, which tells a refusal an allow rule would change from one it
    /// wouldn't (it is no longer shown).
    public var rule: String?
    public var total: Int
  }

  /// The call's refusals and proxy failures, one per distinct report, in order.
  public var problems: [Problem] {
    var order: [Problem] = []
    for run in runs {
      let report = run.report
      let text: String
      switch report.verdict {
      case .allowed: continue
      case .denied where report.webReadCapWords != nil:
        text = "Web read " + (report.webReadCapWords ?? "")
      case .reported:
        text = "Web read, " + report.webReadReportedWords
      case .denied:
        text =
          "Refused \(report.endpoint) — "
          + (report.rule != nil
            ? "not in the sandbox's network rules" : (report.reason ?? "denied by the proxy"))
      case .fatal: text = "Network proxy failed" + (report.reason.map { ": \($0)" } ?? "")
      case .warning:
        text =
          "Network proxy warning" + (report.host == nil ? "" : " (\(report.endpoint))")
          + (report.reason.map { " — \($0)" } ?? "")
      case .other(let verdict):
        text = "Network proxy: \(verdict)" + (report.reason.map { " — \($0)" } ?? "")
      }
      if let index = order.firstIndex(where: { $0.text == text && $0.rule == report.rule }) {
        order[index].total += run.total
      } else {
        order.append(Problem(text: text, rule: report.rule, total: run.total))
      }
    }
    return order
  }

  /// Each allowed report as a line, for the expanded row: `allowed api.github.com:443
  /// × 3`. Refusals and proxy failures are not here: each shows once, as its warning
  /// (`problems`), never again as a plain line (backlog
  /// `20261112205003-macs-isos-network-view-shows`, 13 Nov). `(unsandboxed)` only when
  /// the row doesn't already say so (`rowUnsandboxed`).
  public func lines(rowUnsandboxed: Bool) -> [String] {
    runs.compactMap { run in
      let report = run.report
      guard report.verdict == .allowed else { return nil }
      var line = "allowed \(report.endpoint)"
      if report.unsandboxed, !rowUnsandboxed { line += " (unsandboxed)" }
      if run.total > 1 { line += " × \(run.total)" }
      return line
    }
  }

  /// Why Copy Rule was greyed out for a refusal with no rule (kept for apps that still use it).
  public static let noRuleHelp =
    "No rule to add: the proxy refused this for a reason an allow rule doesn't change"
  /// Copy Rule's tooltip when it had one (kept for apps that still use it).
  public static let copyRuleHelp = "Copy the rule to add to a config.toml's [toolbox] rules"
}

/// MICA's `[rate limit: …]` notices: the usage gauge shows the same, so the transcript
/// draws only one that isn't routine (a rejection), not `allowed` or `allowed_warning`.
public enum RateLimitNotice {
  public static func isRoutine(_ text: String) -> Bool {
    let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return line.hasPrefix("[rate limit: allowed ") || line.hasPrefix("[rate limit: allowed_warning")
  }
}
