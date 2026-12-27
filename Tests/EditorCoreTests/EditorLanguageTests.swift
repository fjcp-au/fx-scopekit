import Foundation
import Testing

@testable import EditorCore

/// The language table and the file routing both apps share.
struct EditorLanguageTests {
  @Test func theSuitesOwnKindsAreKnown() {
    #expect(EditorLanguage(path: "src/main.rs") == .rust)
    #expect(EditorLanguage(path: "App.swift") == .swift)
    #expect(EditorLanguage(path: "a/b/tool.py") == .python)
    #expect(EditorLanguage(path: "Cargo.toml") == .toml)
    #expect(EditorLanguage(path: "data.JSON") == .json)
    #expect(EditorLanguage(path: "ci.yml") == .yaml)
    #expect(EditorLanguage(path: "docs/README.md") == .markdown)
    #expect(EditorLanguage(path: "run.sh") == .bash)
  }

  @Test func nameOnlyFilesAreRecognised() {
    #expect(EditorLanguage(path: "/Users/me/.zshrc") == .bash)
    #expect(EditorLanguage(path: "Cargo.lock") == .toml)
    #expect(EditorLanguage(path: "uv.lock") == .toml)
  }

  @Test func anythingElseIsPlainText() {
    #expect(EditorLanguage(path: "notes.txt") == nil)
    #expect(EditorLanguage(path: "Makefile") == nil)
    #expect(EditorLanguage(path: "") == nil)
  }

  @Test func onlyMarkdownIsProse() {
    #expect(EditorLanguage.markdown.isProse)
    for language in EditorLanguage.allCases where language != .markdown {
      #expect(!language.isProse, "\(language)")
    }
  }

  @Test func textFilesOpenInAnEditorAndTheRestInAViewer() {
    #expect(EditorRouting.opensInEditor(fileName: "main.rs"))
    #expect(EditorRouting.opensInEditor(fileName: "Makefile"))
    #expect(EditorRouting.opensInEditor(fileName: "config.toml"))
    #expect(!EditorRouting.opensInEditor(fileName: "photo.png"))
    #expect(!EditorRouting.opensInEditor(fileName: "paper.pdf"))
    #expect(!EditorRouting.opensInEditor(fileName: "README.md"), "Markdown and SVG have viewers")
    #expect(!EditorRouting.opensInEditor(fileName: "figure.svg"))
  }

  @Test func textIsWhatAnEditorCanTake() {
    #expect(EditorRouting.isText(fileName: "a.md"))
    #expect(EditorRouting.isText(fileName: "a.svg"), "SVG is text, a viewer offers Edit")
    #expect(EditorRouting.isText(fileName: "LICENSE"))
    #expect(!EditorRouting.isText(fileName: "a.png"))
    #expect(!EditorRouting.isText(fileName: "a.zip"))
  }
}
