import Foundation
import MicroProtocol

#if canImport(UniformTypeIdentifiers)
  import UniformTypeIdentifiers
#endif

/// Which kind of session a file opens in (fx-agents-arch's `editor-sessions-design.md`,
/// "Opening an editor"): a text file in an editor, everything else (images, PDFs, Markdown,
/// HTML, SVG, what isn't text) in a viewer. Moved from fx-macroscope's
/// `AppModel+Editors.swift` so the phone answers the same.
public enum EditorRouting {
  /// A transcript link to `fileName` opens an editor (else a viewer).
  public static func opensInEditor(fileName: String) -> Bool {
    ViewerFormat(fileName: fileName) == .other && isText(fileName: fileName)
  }

  /// `fileName` is text an editor can take: by its extension's type, or a name with no
  /// extension (`Makefile`, `README`), or one of the suite's own kinds of file.
  public static func isText(fileName: String) -> Bool {
    let ext = (fileName as NSString).pathExtension.lowercased()
    if ext.isEmpty { return true }
    if knownText.contains(ext) { return true }
    #if canImport(UniformTypeIdentifiers)
      guard let type = UTType(filenameExtension: ext) else { return false }
      return type.conforms(to: .text) || type.conforms(to: .sourceCode)
        || type.conforms(to: .propertyList) || type.conforms(to: .json)
    #else
      return false
    #endif
  }

  /// Kinds of text whose type the system may not know as text.
  private static let knownText: Set<String> = [
    "md", "markdown", "toml", "yaml", "yml", "json", "jsonl", "rs", "swift", "py", "sh", "bash",
    "zsh", "txt", "csv", "tsv", "ini", "cfg", "conf", "lock", "gitignore", "svg", "html", "htm",
    "css", "js", "ts", "c", "h", "cpp", "hpp", "m", "go", "rb", "pl", "lua", "sql", "xml",
    "plist", "env", "log",
  ]
}
