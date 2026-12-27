import Foundation


/// One conversation: the model and provider it uses (the provider by id, never the key) and its messages.
public struct NanoConversation: Codable, Equatable, Identifiable, Sendable {
  /// Also the file's name in the store, so it holds only letters, digits, `-` and `_`.
  public var id: String
  public var providerID: String
  public var model: String
  public var created: Date
  /// An optional system prompt.
  public var system: String?
  public var messages: [NanoMessage]

  public init(
    id: String = UUID().uuidString, providerID: String, model: String, created: Date = Date(),
    system: String? = nil, messages: [NanoMessage] = []
  ) {
    self.id = id
    self.providerID = providerID
    self.model = model
    self.created = created
    self.system = system
    self.messages = messages
  }

  /// The longest title, in characters.
  public static let titleLimit = 60

  /// The first message, trimmed to one line; a placeholder while there is none.
  public var title: String {
    guard let first = messages.first(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
    else { return "New chat" }
    let line = first.text.split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .first { !$0.isEmpty } ?? ""
    let collapsed = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
    guard collapsed.count > Self.titleLimit else { return collapsed }
    return String(collapsed.prefix(Self.titleLimit - 1)).trimmingCharacters(in: .whitespaces) + "…"
  }

  /// When the conversation last changed: its last message, or its creation.
  public var lastActivity: Date { messages.last?.created ?? created }
}


/// What a conversation list shows, without the messages.
public struct NanoConversationSummary: Equatable, Identifiable, Sendable {
  public var id: String
  public var title: String
  public var providerID: String
  public var model: String
  public var created: Date
  public var lastActivity: Date
  public var messageCount: Int

  public init(_ conversation: NanoConversation) {
    id = conversation.id
    title = conversation.title
    providerID = conversation.providerID
    model = conversation.model
    created = conversation.created
    lastActivity = conversation.lastActivity
    messageCount = conversation.messages.count
  }
}
