/// A JSON value, for the free-form parts of a tool call (its arguments): Hashable and
/// Sendable, unlike what JSONSerialization hands back. Here, with no dependencies, so
/// the shared tool-row formatting (`MacsShared.ToolArgumentLines`) reads the same value
/// MicroProtocol decodes: `MicroProtocol.MicaJSONValue` is a typealias of it (11 Nov;
/// MicroProtocol's own type until then).
public enum ToolArgumentValue: Hashable, Sendable {
  case null
  case bool(Bool)
  case number(Double)
  case string(String)
  case array([ToolArgumentValue])
  case object([String: ToolArgumentValue])

  public var string: String? {
    if case .string(let value) = self { value } else { nil }
  }
}
