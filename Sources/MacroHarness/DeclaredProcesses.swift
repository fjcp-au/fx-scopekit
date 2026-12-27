import Foundation
import MacsSharedCore

// The processes a microspace declares (fx-macroharness `docs/protocol.md`, "Declared
// processes"; backlog item 074504): long-running scripts the harness runs as its children.
// The harness sends one `processes` event with every declared process, whole, on each change
// and to a new client after the tree; a front end draws a Services row from it. A harness that
// offers them names `processes` in `hello.features` (`HarnessFeature.processes`).

/// Where a declared process stands.
public enum HarnessProcessState: Equatable, Hashable, Sendable {
  case running
  case restarting
  /// Five exits within ten minutes; the harness tries again every ten minutes.
  case failed
  /// Another harness of the macrospace runs it.
  case elsewhere
  /// A client stopped it (`process-stop`); it stays so until `process-start`.
  case stopped
  /// A state this build doesn't know, as sent.
  case unknown(String)

  init(wire: String) {
    switch wire {
    case "running": self = .running
    case "restarting": self = .restarting
    case "failed": self = .failed
    case "elsewhere": self = .elsewhere
    case "stopped": self = .stopped
    default: self = .unknown(wire)
    }
  }
}

/// One declared process, from an item of the `processes` event.
public struct HarnessDeclaredProcess: Equatable, Hashable, Sendable {
  /// Its name in the microspace's `processes.toml`.
  public var name: String
  /// Its label (`title` in its declaration, maha's item 231716); nil when it has none or an
  /// odd one: an app then labels the row with `name`. Untrusted: control characters dropped.
  public var title: String?
  /// Its microspace's location, as `microspaces` lists it.
  public var microspace: String
  public var state: HarnessProcessState
  /// Its process id; nil unless this harness runs it.
  public var pid: Int?
  /// The absolute path of its log file.
  public var log: String

  public init(
    name: String, title: String? = nil, microspace: String, state: HarnessProcessState,
    pid: Int? = nil, log: String
  ) {
    self.name = name
    self.title = title
    self.microspace = microspace
    self.state = state
    self.pid = pid
    self.log = log
  }

  /// An item with a `name`, a `microspace` and a `state`; nil when one is missing. A missing
  /// `log` reads as empty.
  init?(object: [String: Any]) {
    guard let name = object["name"] as? String, let microspace = object["microspace"] as? String,
      let state = object["state"] as? String
    else { return nil }
    self.init(
      name: name, title: UntrustedText.display(object["title"] as? String, max: 80),
      microspace: microspace, state: HarnessProcessState(wire: state),
      pid: (object["pid"] as? NSNumber).flatMap { $0.isBoolean ? nil : $0.intValue }, log: object["log"] as? String ?? "")
  }
}
