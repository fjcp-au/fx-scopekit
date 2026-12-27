import Foundation

/// Text a program or a file produced, for the human to read as it is (item 084235,
/// `show` on a `tool-result` and a `tool_result` entry since fx-microprotocol 8.1.0,
/// `docs/tool-output.md`): drawn as a card under the call, never as the model's words.
public struct ShownText: Equatable, Hashable, Sendable {
  /// How the text is drawn.
  public enum Format: String, Equatable, Hashable, Sendable {
    /// Rendered as markdown.
    case markdown
    /// As written, in monospace (a log, code, a listing).
    case text
  }

  public var format: Format
  /// The whole text shown, within the harness's cap.
  public var text: String
  /// The folder its relative links resolve against, in `Workdir`'s form (`$/`, `$/docs/`);
  /// nil when it is outside the microspace or the harness sent none: relative links are then
  /// not followed.
  public var base: String?

  public init(format: Format = .markdown, text: String, base: String? = nil) {
    self.format = format
    self.text = text
    self.base = base
  }

  /// The decoded `show` object; nil when it has no `text`. A format this build doesn't know is
  /// drawn as plain text (`text`), the safe reading; an absent one is markdown, the default.
  init?(_ fields: MicaMessage.Fields) {
    guard let text = fields.string("text") else { return nil }
    self.init(
      format: fields.string("format").map { Format(rawValue: $0) ?? .text } ?? .markdown,
      text: text, base: fields.string("base").flatMap { $0.isEmpty ? nil : $0 })
  }

  /// The `show` object of an event or an entry, when it has one.
  static func decode(from fields: MicaMessage.Fields) -> ShownText? {
    fields.object("show").flatMap { ShownText(MicaMessage.Fields($0)) }
  }

  /// The card's heading, from the call's own arguments: `Output of <command>` for a command, the
  /// path for a file, `Output` when it has neither.
  public static func label(arguments: [String: MicaJSONValue]?) -> String {
    if case .string(let command)? = arguments?["command"], !command.isEmpty {
      return "Output of " + command
    }
    if case .string(let path)? = arguments?["path"], !path.isEmpty { return path }
    return "Output"
  }
}
