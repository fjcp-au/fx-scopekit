import Foundation

/// A relative link in a card of shown text (item 084235), resolved against the card's `base`,
/// the folder the text came from (`$/`, `$/docs/`, in `WorkdirForm`'s form).
public enum ShownLink {
  /// The `$/` path a link points at; nil when it isn't a path in the microspace: a link with a
  /// scheme (`https:`, `mailto:`), one that is only a fragment, a relative one with no `base`
  /// (the folder was outside the microspace), and one that climbs out of the microspace.
  /// A `$/` link is itself; a link starting with `/` is the microspace's root, as in the
  /// answer's links. A `?query` or `#fragment` is dropped, and percent escapes in the path
  /// are decoded (`my%20notes.md` is `my notes.md`).
  public static func resolve(_ link: String, base: String?) -> String? {
    var path = link
    if let cut = path.firstIndex(where: { $0 == "#" || $0 == "?" }) {
      path = String(path[..<cut])
    }
    guard !path.isEmpty, !hasScheme(path) else { return nil }
    var parts: [String]
    if path.hasPrefix("$/") {
      parts = []
      path.removeFirst(2)
    } else if path.hasPrefix("/") {
      parts = []
    } else {
      guard let base, base.hasPrefix("$/") else { return nil }
      parts = base.dropFirst(2).split(separator: "/").map(String.init)
    }
    for part in path.split(separator: "/") {
      switch part {
      case ".": continue
      case "..":
        guard !parts.isEmpty else { return nil }
        parts.removeLast()
      default: parts.append(String(part).removingPercentEncoding ?? String(part))
      }
    }
    let trailing = path.hasSuffix("/") && !parts.isEmpty ? "/" : ""
    return "$/" + parts.joined(separator: "/") + trailing
  }

  private static func hasScheme(_ path: String) -> Bool {
    guard let colon = path.firstIndex(of: ":") else { return false }
    let scheme = path[..<colon]
    return !scheme.isEmpty && !scheme.contains("/")
      && scheme.allSatisfy { $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == "." }
  }
}
