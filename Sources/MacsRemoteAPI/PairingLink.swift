import Foundation

/// The pairing link MACS shows as a QR code: `http://<host>:<port>/?t=<token>`. The Mac
/// builds it; the iPhone app parses it back into a server address and a token.
public struct PairingLink: Equatable, Sendable {
  /// The server root, without the token: `http://example-mac.local:8787/`.
  public var baseURL: URL
  public var token: String

  /// The query item that carries the token.
  static let tokenQueryItem = "t"

  public init(baseURL: URL, token: String) {
    self.baseURL = baseURL
    self.token = token
  }

  /// The link for `host:port` and `token`, as the QR encodes it.
  public static func url(host: String, port: UInt16, token: String) -> URL? {
    URL(string: "http://\(host):\(port)/?\(Self.tokenQueryItem)=\(token)")
  }

  /// The QR'd link as `url(host:port:token:)` wrote it.
  public var url: URL? {
    guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
    else { return nil }
    components.queryItems = [URLQueryItem(name: Self.tokenQueryItem, value: token)]
    return components.url
  }

  /// Parses a scanned or pasted link: http(s), a host, and a non-empty `t`. Anything
  /// else is nil. Whitespace around a pasted link is ignored; the path and any other
  /// query items are dropped.
  public init?(string: String) {
    let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
    guard var components = URLComponents(string: trimmed),
      let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
      let host = components.host, !host.isEmpty,
      let token = components.queryItems?.first(where: { $0.name == Self.tokenQueryItem })?
        .value,
      !token.isEmpty
    else { return nil }
    components.scheme = scheme
    components.path = "/"
    components.query = nil
    components.fragment = nil
    guard let base = components.url else { return nil }
    self.init(baseURL: base, token: token)
  }

  /// "example-mac.local" for display: the host without port or scheme.
  public var hostName: String { baseURL.host ?? baseURL.absoluteString }
}
