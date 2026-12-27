import Foundation

/// The web view of a viewer session (fx-agents-arch's viewer sessions design): how an
/// SVG or HTML file, and the files it links to, reach a `WKWebView` that can touch
/// neither the network nor the disk.
///
/// - **A private URL scheme:** the document is `fx-viewer://doc/…/<its path>`, so the
///   page's relative links resolve as they would on disk, and every load comes to the
///   app (`ViewerSchemeHandler`), which answers from the viewer session.
/// - **Nothing else loads:** `blockRules` is a content rule list that blocks every URL
///   but the private scheme's and `data:`.
/// - **JavaScript is off,** always.
///
/// The pure parts are here, with no WebKit, so they are tested anywhere.
public enum ViewerWeb {
  public static let scheme = "fx-viewer"
  public static let host = "doc"

  /// Folders put above the microspace's root in a document's URL, so a link that
  /// climbs out of the root (`../other/x.png`) is still seen as one: a URL can't climb
  /// above its own root, and the viewer session, not the web view, says what's allowed.
  static let padding = Array(repeating: "-", count: 8)

  /// The URL a document at `path` (relative to its microspace's root) is loaded from.
  public static func url(ofDocument path: String) -> URL {
    var components = URLComponents()
    components.scheme = scheme
    components.host = host
    components.path = "/" + (padding + parts(path)).joined(separator: "/")
    return components.url ?? URL(string: "\(scheme)://\(host)/")!
  }

  /// What a URL the page asked for is, for the document at `document`: nil for one
  /// that isn't the private scheme's.
  public static func target(of url: URL, document: String) -> Target? {
    guard url.scheme?.lowercased() == scheme, url.host == host else { return nil }
    let asked = parts(url.standardized.path)
    let own = padding + parts(document)
    if asked == own { return .document }
    let folder = Array(own.dropLast())
    var shared = 0
    while shared < folder.count, shared < asked.count, folder[shared] == asked[shared] {
      shared += 1
    }
    let climb = Array(repeating: "..", count: folder.count - shared)
    let relative = (climb + asked[shared...]).joined(separator: "/")
    return relative.isEmpty ? nil : .resource(relative)
  }

  public enum Target: Equatable, Sendable {
    /// The document itself.
    case document
    /// A file it links to: its path relative to the document's folder, `/`-separated,
    /// as a viewer's resource request takes it.
    case resource(String)
  }

  /// What a link the human clicked does.
  public enum Link: Equatable, Sendable {
    /// A place in the same page: the web view goes there itself.
    case anchor
    /// An address on the web: for the default browser.
    case web(URL)
    /// Another file, relative to the document's folder: for another viewer.
    case file(String)
    /// Nothing (a scheme that is neither).
    case none
  }

  /// What a clicked link to `url` does, in the document at `document`.
  public static func link(to url: URL, document: String) -> Link {
    switch url.scheme?.lowercased() {
    case "http", "https", "mailto":
      return .web(url)
    case scheme:
      switch target(of: url, document: document) {
      case .document: return .anchor
      case .resource(let path): return .file(path)
      case nil: return .none
      }
    default:
      return .none
    }
  }

  /// The content rule list (WebKit's JSON): every load is blocked, then the private
  /// scheme's and `data:` URLs (which reach nothing) are let through.
  public static let blockRules = """
    [
      {"trigger": {"url-filter": ".*"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^\(scheme):"}, "action": {"type": "ignore-previous-rules"}},
      {"trigger": {"url-filter": "^data:"}, "action": {"type": "ignore-previous-rules"}}
    ]
    """

  /// The rule list's name in its store: changed whenever the rules are.
  public static let blockRulesName = "fx-viewer-block-1"

  /// A path's parts: no empty ones, no `.`.
  private static func parts(_ path: String) -> [String] {
    path.split(separator: "/").map(String.init).filter { $0 != "." }
  }
}
