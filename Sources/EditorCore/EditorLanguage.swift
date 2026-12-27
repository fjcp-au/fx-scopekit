import Foundation

/// The languages the editor highlights, by the file's extension (or name): the suite's
/// own first (Rust, Swift, Python, TOML, JSON, YAML, Markdown, shell), then the rest the
/// Mac's tree-sitter grammars offer. Anything else is plain text. Moved from
/// fx-macroscope's `EditorTextComponent.swift`: the names and the table are shared, and
/// each app maps a language to its own highlighter (the Mac's `treeSitter`, an extension
/// in its own target), so no grammar is linked here.
public enum EditorLanguage: String, CaseIterable, Sendable {
  case bash, c, cpp, csharp, css, go, html, java, javascript, json, markdown, php, python
  case ruby, rust, sql, swift, toml, typescript, yaml

  /// The language of the file at `path`, or nil for plain text.
  public init?(path: String) {
    let name = (path as NSString).lastPathComponent.lowercased()
    switch name {
    case ".bashrc", ".bash_profile", ".profile", ".zshrc", ".zprofile", ".zshenv":
      self = .bash
      return
    case "cargo.lock", "uv.lock":
      self = .toml
      return
    default: break
    }
    switch (name as NSString).pathExtension {
    case "sh", "bash", "zsh", "command": self = .bash
    case "c", "h": self = .c
    case "cc", "cpp", "cxx", "hh", "hpp", "hxx", "mm": self = .cpp
    case "cs": self = .csharp
    case "css": self = .css
    case "go": self = .go
    case "htm", "html": self = .html
    case "java": self = .java
    case "cjs", "js", "jsx", "mjs": self = .javascript
    case "json", "jsonl", "geojson": self = .json
    case "markdown", "md", "mdx": self = .markdown
    case "php": self = .php
    case "py", "pyi": self = .python
    case "rb": self = .ruby
    case "rs": self = .rust
    case "sql": self = .sql
    case "swift": self = .swift
    case "toml": self = .toml
    case "ts", "tsx", "mts", "cts": self = .typescript
    case "yaml", "yml": self = .yaml
    default: return nil
    }
  }

  /// Whether the language is prose, for the phone's soft wrap default (design: "Wrap").
  public var isProse: Bool { self == .markdown }
}
