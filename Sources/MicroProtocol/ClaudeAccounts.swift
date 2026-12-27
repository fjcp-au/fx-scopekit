import Foundation
import MacsSharedCore

/// Every Claude account's last figures, from the `claude-accounts` line (fx-microprotocol's
/// `docs/emergency-provider.md`, "The accounts' figures"): the macro harness sends it to every
/// client, a last value replayed on attach, at each change. It carries names and figures only,
/// never an email, a path or a token. The gauge rule: a client reads `claude-accounts` once it
/// has seen one, and `usage-limits` otherwise (an older harness sends only that).
/// MacroHarness carries the line as text (`HarnessMessage.claudeAccounts(payload:)`); this
/// decodes it, as `MicaMessage` does a `usage-limits` payload.
public struct ClaudeAccounts: Equatable, Sendable {
  /// One account of `claude-accounts.json`.
  public struct Account: Equatable, Sendable {
    /// The account's name (untrusted: control characters dropped, cut to 32).
    public var name: String
    /// The name to show (mitp 7.14.0's `shown`, display-cleaned; the mapping of `name` when the
    /// wire has none: `default` reads `anthropic1`). Requests carry `name`, never this.
    public var shown: String
    /// Agents run on it now (the wire sends it only when true).
    public var active: Bool
    /// Its newest figures; nil when none was seen. A window is never dropped once it has reset:
    /// `UsageGauge.accountRows` words it as free since the reset. An account with no 5-hour
    /// window (`default`) has its weekly window alone.
    public var usage: MicaUsageLimits?
    /// Its newest extra-usage figures (fx-microprotocol 7.12.0), the `usage-spend` event's own
    /// shape; nil when none was seen. Show an account's Extra usage and balance from this, never
    /// from a `usage-spend` line of another account.
    public var spend: UsageSpend?

    public init(
      name: String, shown: String? = nil, active: Bool = false, usage: MicaUsageLimits? = nil,
      spend: UsageSpend? = nil
    ) {
      self.name = name
      self.shown = shown ?? ClaudeAccountName.shown(name)
      self.active = active
      self.usage = usage
      self.spend = spend
    }

    /// The account's window rows at `now`, as `UsageGauge.accountRows` words them; empty when
    /// no figures were seen.
    public func rows(now: Date = Date(), timeZone: TimeZone = .current)
      -> [UsageGauge.AccountWindowRow]
    {
      usage.map { UsageGauge.accountRows($0, now: now, timeZone: timeZone) } ?? []
    }
  }

  /// One per account, in the file's order.
  public var accounts: [Account]
  /// The emergency providers the macrospace's config names, for the all-agents menus; empty
  /// when none is set.
  public var emergencyProviders: [String]

  public init(accounts: [Account] = [], emergencyProviders: [String] = []) {
    self.accounts = accounts
    self.emergencyProviders = emergencyProviders
  }

  /// The accounts in a decoded `claude-accounts` object. An account without a name is skipped;
  /// a missing `accounts` is an empty list (a harness with none), not a failure.
  public init(object: [String: Any]) {
    let f = MicaMessage.Fields(object)
    accounts = ((object["accounts"] as? [Any]) ?? []).compactMap { item in
      guard let account = item as? [String: Any],
        let name = UntrustedText.display(account["name"] as? String)
      else { return nil }
      let a = MicaMessage.Fields(account)
      return Account(
        name: name, shown: UntrustedText.display(account["shown"] as? String),
        active: a.bool("active") ?? false,
        usage: a.object("usage").flatMap(MicaUsageLimits.init(object:)),
        spend: a.object("spend").flatMap(UsageSpend.init(object:)))
    }
    emergencyProviders = f.strings("emergency_providers").compactMap {
      UntrustedText.display($0)
    }
  }

  /// The line (the payload of `HarnessMessage.claudeAccounts`): nil when it isn't a JSON
  /// object of type `claude-accounts`.
  public init?(line: String) {
    guard let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
      object["type"] as? String == "claude-accounts"
    else { return nil }
    self.init(object: object)
  }

  /// The account the agents run on now, when exactly one is marked; nil for none or several.
  public var active: Account? {
    let marked = accounts.filter(\.active)
    return marked.count == 1 ? marked[0] : nil
  }

  /// The account named `name`, if any.
  public func account(named name: String) -> Account? {
    accounts.first { $0.name == name }
  }
}
