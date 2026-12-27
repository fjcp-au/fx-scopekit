import Foundation


/// Which API a provider speaks.
public enum NanoProviderKind: String, Codable, CaseIterable, Sendable {
  /// Anthropic's Messages API.
  case anthropic
  /// Any OpenAI-compatible chat-completions endpoint: OpenAI itself, OpenRouter, a local server.
  case openAICompatible = "openai-compatible"

  /// What a settings list calls the kind.
  public var title: String {
    switch self {
    case .anthropic: "Anthropic"
    case .openAICompatible: "OpenAI-compatible"
    }
  }
}


/// A provider's settings, as the app keeps them. The key is never part of it: the app holds the key (in the Keychain) and passes it in with each call.
public struct NanoProvider: Codable, Equatable, Hashable, Identifiable, Sendable {
  /// A stable id: conversations remember their provider by it.
  public var id: String
  /// What the settings list shows.
  public var name: String
  public var kind: NanoProviderKind
  /// The API's base URL, for example `https://api.anthropic.com` or `https://openrouter.ai/api/v1`. `/v1` is added when the URL does not already end in a version segment (see `endpoint(_:)`).
  public var baseURL: URL
  /// The model a new conversation starts with, when the provider has one chosen.
  public var defaultModel: String?
  /// False for a local server that takes no key.
  public var requiresKey: Bool

  public static let anthropicBaseURL = URL(string: "https://api.anthropic.com")!
  public static let openAIBaseURL = URL(string: "https://api.openai.com/v1")!

  /// The base URL a new provider of this kind starts with.
  public static func defaultBaseURL(for kind: NanoProviderKind) -> URL {
    switch kind {
    case .anthropic: anthropicBaseURL
    case .openAICompatible: openAIBaseURL
    }
  }

  public init(
    id: String = UUID().uuidString, name: String, kind: NanoProviderKind, baseURL: URL? = nil,
    defaultModel: String? = nil, requiresKey: Bool = true
  ) {
    self.id = id
    self.name = name
    self.kind = kind
    self.baseURL = baseURL ?? Self.defaultBaseURL(for: kind)
    self.defaultModel = defaultModel
    self.requiresKey = requiresKey
  }

  /// The URL of an API path (`messages`, `chat/completions`, `models`) under the base URL; `/v1` is added unless the base URL already ends in a version segment.
  public func endpoint(_ path: String) -> URL {
    var base = baseURL.absoluteString
    while base.hasSuffix("/") { base.removeLast() }
    let last = base.split(separator: "/", omittingEmptySubsequences: true).last.map(String.init)
    let versioned = last.map(Self.isVersionSegment) ?? false
    return URL(string: base + (versioned ? "" : "/v1") + "/" + path) ?? baseURL
  }

  static func isVersionSegment(_ segment: String) -> Bool {
    guard segment.count >= 2, segment.first == "v" else { return false }
    return segment.dropFirst().allSatisfy { $0.isASCII && $0.isNumber }
  }
}


/// A model a provider lists. A model id may also be typed in: nothing requires the id to be in the list.
public struct NanoModel: Codable, Equatable, Hashable, Identifiable, Sendable {
  public var id: String
  /// The provider's own name for it, when it gives one.
  public var displayName: String?
  public var created: Date?

  public init(id: String, displayName: String? = nil, created: Date? = nil) {
    self.id = id
    self.displayName = displayName
    self.created = created
  }
}
