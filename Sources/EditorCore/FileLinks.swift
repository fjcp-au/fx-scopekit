import Foundation

/// The rule for which file a transcript link opens (035721), kept once for the phone and the
/// Mac: an answer's link and a file tool's headline both go through `resolve`. Each app keeps
/// its own wrapping (a viewer route, a file URL); web links and other schemes stay the app's.
public enum FileLinks {
  /// Where a link is read from.
  public struct Base: Equatable, Sendable {
    /// The agent's microspace: absolute, no trailing `/`.
    public let microspace: String
    /// The window's macrospace root: absolute, no trailing `/`; nil with none (empty counts as nil).
    public let macrospace: String?
    /// What `~/` means; nil where `~` opens nothing (the phone).
    public let home: String?

    public init(microspace: String, macrospace: String? = nil, home: String? = nil) {
      self.microspace = Self.trimmed(microspace)
      let root = macrospace.map(Self.trimmed)
      self.macrospace = (root?.isEmpty ?? true) ? nil : root
      self.home = home.map(Self.trimmed)
    }

    private static func trimmed(_ path: String) -> String {
      var result = path
      while result.count > 1, result.hasSuffix("/") { result.removeLast() }
      return result
    }
  }

  /// What a link names.
  public struct Resolved: Equatable, Sendable {
    /// Absolute, with `.`, `..` and doubled `/` gone.
    public var path: String
    /// The place split off the link, if it had one.
    public var place: EditorPlace?
    /// The path lies strictly under the macrospace root, or with no root under the microspace.
    public var inside: Bool
  }

  /// The file `link` names, or nil when it names none (or climbs out of where it may).
  /// An absolute path outside the bound, with no `..`, comes back with `inside` false:
  /// each app decides what to do with it.
  public static func resolve(_ link: String, base: Base) -> Resolved? {
    guard !link.isEmpty, !link.contains("\n"), !link.contains("\r") else { return nil }
    var text = link
    if text.hasPrefix("file:") {
      text = String(text.dropFirst(5))
      if text.hasPrefix("//") {
        let rest = text.dropFirst(2)
        let slash = rest.firstIndex(of: "/") ?? rest.endIndex
        let host = rest[..<slash]
        guard host.isEmpty || host == "localhost" else { return nil }
        text = String(rest[slash...])
      }
    }
    text = text.removingPercentEncoding ?? text
    let (given, place) = EditorPlaces.split(link: text)
    guard !given.isEmpty, given == given.trimmingCharacters(in: .whitespaces),
      !given.contains("://")
    else { return nil }

    var path = given
    if path.hasPrefix("$(macrospace)/") {
      guard let root = base.macrospace else { return nil }
      path = root + "/" + path.dropFirst("$(macrospace)/".count)
    } else if path.hasPrefix("$/") {
      path = base.microspace + "/" + path.dropFirst(2)
    } else if path.hasPrefix("~/") {
      guard let home = base.home else { return nil }
      path = home + "/" + path.dropFirst(2)
    } else if path.hasPrefix("$") || path.hasPrefix("~") {
      return nil
    } else if !path.hasPrefix("/") {
      guard path.contains("/") || !(path as NSString).pathExtension.isEmpty else { return nil }
      path = base.microspace + "/" + path
    }

    guard let parts = normalised(path.hasPrefix("/") ? String(path.dropFirst()) : path) else {
      return nil
    }
    let absolute = "/" + parts
    let bound = base.macrospace ?? base.microspace
    let inside = absolute.hasPrefix(bound + "/")
    let climbs = given.split(separator: "/").contains("..")
    if climbs, !inside { return nil }
    return Resolved(path: absolute, place: place, inside: inside)
  }

  /// `a/./b/../c` as `a/c`, with no leading `/`; nil when it climbs out of where it starts,
  /// or names nothing.
  public static func normalised(_ path: String) -> String? {
    var parts: [Substring] = []
    for part in path.split(separator: "/") where part != "." {
      if part == ".." {
        guard !parts.isEmpty else { return nil }
        parts.removeLast()
      } else {
        parts.append(part)
      }
    }
    return parts.isEmpty ? nil : parts.joined(separator: "/")
  }
}
