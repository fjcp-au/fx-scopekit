import Foundation

/// A Claude account's name as shown (mitp's `claude_accounts::shown`, item 123640): the base
/// account's stored name `default` reads `anthropic1`, as the numbered `anthropic2`, `anthropic3`
/// name the others; any other name is itself. The stored
/// name never changes: it is what requests carry.
public enum ClaudeAccountName {
  /// The name to show for the stored `name`.
  public static func shown(_ name: String) -> String {
    name == "default" ? "anthropic1" : name
  }
}
