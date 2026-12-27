import Foundation
import MacsSharedCore

/// What an agent that isn't running will start with (`starts_with`; fx-microprotocol
/// `docs/starts-with.md`, `agents::StartsWith`): sent on a `conversations` item, and on an
/// asleep file session's summary beside `starred`. A front end shows what it is sent and
/// never resolves it: only the harness's config code maps a tier to a provider and a model.
///
/// Every text is untrusted (`UntrustedText`: control characters dropped, cut to 32), the
/// account's name above all.
public struct HarnessStartsWith: Equatable, Hashable, Sendable {
  /// The provider, as `provider-changed`'s: `claude-code`, `anthropic`. Empty when the wire
  /// left it out, so a front end shows nothing it cannot say.
  public var provider: String
  /// The model's name, as the provider knows it (`opus`). Empty when the wire left it out.
  public var model: String
  /// The tier it resolves to or pins (`large`); nil when there is none.
  public var tier: String?
  /// The Claude account it uses, by name only; nil when none.
  public var account: String?

  public init(
    provider: String = "", model: String = "", tier: String? = nil, account: String? = nil
  ) {
    self.provider = provider
    self.model = model
    self.tier = tier
    self.account = account
  }

  /// Neither a provider nor a model: nothing a front end can say.
  public var isEmpty: Bool { provider.isEmpty && model.isEmpty }

  /// The `starts_with` object as the harness wrote it. A key a newer build adds is ignored;
  /// a missing `provider` or `model` reads as empty, a missing or empty `tier` or `account`
  /// as nil.
  init(object: [String: Any]) {
    let f = HarnessMessage.Fields(object)
    self.init(
      provider: UntrustedText.display(f.string("provider")) ?? "",
      model: UntrustedText.display(f.string("model")) ?? "",
      tier: UntrustedText.display(f.string("tier")),
      account: UntrustedText.display(f.string("account")))
  }

  /// The `starts_with` of a decoded message object; nil when it has none (an older harness,
  /// an orphan, a `meta.json` that won't read) or it isn't an object.
  static func from(_ object: [String: Any]) -> HarnessStartsWith? {
    (object["starts_with"] as? [String: Any]).map(HarnessStartsWith.init(object:))
  }
}
