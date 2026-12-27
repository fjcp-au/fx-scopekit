// swift-tools-version: 6.4
import PackageDescription

// The Swift packages the scopes' apps share, one package at this repo's root: the
// libraries fx-macroscope (macOS) and fx-isoscope (iOS) build against, each pinned to a
// tagged release of this repo, never a live checkout. Moved out of fx-macroscope's
// `Packages/` (the user, 15 Nov 2026) with their history, so the packages and both apps can
// be worked on in parallel. The public API is unchanged: an app switches with no code
// changes, its imports staying the same.
//
// The five libraries, as they were as five packages under `Packages/`:
// - MacsShared, in two libraries:
//   - MacsSharedCore: Foundation only, no dependencies, builds on Linux. The tool-call
//     attention enum (MicroProtocol's MicaAttention is a typealias of
//     MacsSharedCore.ToolAttention), the spinner physics, the session status kinds and
//     the working directory's form.
//   - MacsShared: the presentation's data and logic both screens share (the markdown
//     parser, the transcript's row models, formatting), on swift-markdown, with no SwiftUI
//     since 9.0.0; it depends on MicroProtocol too, since 7.3.0, for the transcript's rows.
// - MacsSharedSwiftUI (9.0.0): the SwiftUI views and colors that were in MacsShared (the transcript's
//   rows and markdown, the live tool output, the running mark, the cache countdown, the call
//   network, the viewer's web view, the progress and filter bars). It re-exports MacsShared one way:
//   an app file that draws a view imports this module, which also brings in MacsShared. MacsShared no longer imports SwiftUI,
//   so an AppKit app links no SwiftUI through it.
// - MacsRemoteAPI: the pairing link and the transcript's wire shapes, shared by the Mac
//   app and the iPhone app. Foundation only, depending on nothing.
// - MicroProtocol: MICA's `--serve` protocol as the Mac speaks it: the wire types, line
//   framing, the process client (`MicaSession`) and the transcript a protocol session
//   draws. Foundation only; depends on MacsSharedCore.
// - EditorCore: what an editor is, apart from drawing it: find and replace, places and
//   go to line, the text edits, the line endings and invisibles, the language table, the
//   banner and status words, the merge choices, the routing of a file to an editor and the
//   file-link rule (`FileLinks`).
//   Foundation and Observation only (no AppKit, UIKit or SwiftUI), so the Mac's and the
//   phone's editors say and do the same; depends on MicroProtocol.
// - NanoChat: the nanoagents' chat library: provider clients (Anthropic Messages and
//   OpenAI-compatible chat completions, both streaming) behind one protocol, the models
//   lists, plain error categories, and the conversation store. Foundation only (no UI and
//   no Keychain: the app passes the key in), depending on nothing.
// - MacroHarness: fx-macroharness's protocol as a client speaks it: the wire types, the
//   transport-free client and the stdio transport. Foundation only; depends on MamaProtocol
//   and, since 7.4.0, MacsSharedCore (the summary's `limit` is its `LimitStatus`).
// - MamaProtocol: fx-macromail's mover protocol as the Mac speaks it: the wire types, the
//   process client (`MacromailSession`) and the state a window's Macromail pane shows.
//   Foundation only, depending on nothing.
// - ShellMarks: what a folder session's shell output is, row by row: the OSC 7717 kind and
//   `sent` marks, the row tagger and the dimming decision, over a small `ShellGrid`
//   protocol, so Foundation only, depending on nothing.
// - ShellMarksSwiftTerm: the adapter that feeds the tagger from SwiftTerm's `Terminal`.
//   Its own product, so only an app that draws a SwiftTerm terminal builds SwiftTerm.
let package = Package(
  name: "fx-scopekit",
  platforms: [
    .macOS(.v27),
    .iOS(.v27),
  ],
  products: [
    .library(name: "MacsShared", targets: ["MacsShared", "MacsSharedCore", "MicroProtocol"]),
    .library(
      name: "MacsSharedSwiftUI",
      targets: ["MacsSharedSwiftUI", "MacsShared", "MacsSharedCore", "MicroProtocol"]),
    .library(name: "MacsSharedCore", targets: ["MacsSharedCore"]),
    .library(name: "MacsRemoteAPI", targets: ["MacsRemoteAPI"]),
    // Lists MacsSharedCore too, as MacsShared does: MicroProtocol calls its functions
    // (`WorkdirForm`), and Xcode's dynamic product for it only links what it lists.
    .library(name: "MicroProtocol", targets: ["MicroProtocol", "MacsSharedCore"]),
    // Lists its dependencies too, as MicroProtocol does, for Xcode's dynamic product.
    .library(name: "EditorCore", targets: ["EditorCore", "MicroProtocol", "MacsSharedCore"]),
    .library(name: "NanoChat", targets: ["NanoChat"]),
    // Lists MamaProtocol too (`MailRecipients` reads its `Microbox`), as EditorCore lists its own.
    // Lists MacsSharedCore too (the summary's `limit` is its `LimitStatus`).
    .library(name: "MacroHarness", targets: ["MacroHarness", "MamaProtocol", "MacsSharedCore"]),
    .library(name: "MamaProtocol", targets: ["MamaProtocol"]),
    // FXLog (24.1.0): the suite's plain logs, with no dependencies: the line, the file names, the shared writer.
    .library(name: "FXLog", targets: ["FXLog"]),
    .library(name: "ShellMarks", targets: ["ShellMarks"]),
    .library(name: "ShellMarksSwiftTerm", targets: ["ShellMarksSwiftTerm"]),
  ],
  dependencies: [
    // CommonMark AST for rendering MICA's markdown answers natively on both screens
    // (cmark-based, the Swift team's parser DocC uses). Pinned exactly, as MacsShared
    // pinned it when it was its own package.
    .package(url: "https://github.com/swiftlang/swift-markdown.git", exact: "0.6.0"),
    // The terminal emulator both apps draw; only ShellMarksSwiftTerm builds against it.
    // The same exact version as fx-macroscope and fx-isoscope pin.
    .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.99.0"),
  ],
  targets: [
    .target(name: "MacsSharedCore"),
    .target(
      name: "MacsShared",
      dependencies: [
        "MacsSharedCore", "MicroProtocol",
        .product(name: "Markdown", package: "swift-markdown"),
      ]),
    .target(
      name: "MacsSharedSwiftUI",
      dependencies: ["MacsShared", "MacsSharedCore", "MicroProtocol", "FXLog"]),
    .target(name: "MacsRemoteAPI"),
    .target(
      name: "MicroProtocol",
      dependencies: ["MacsSharedCore", "FXLog"]),
    .target(
      name: "EditorCore",
      dependencies: ["MicroProtocol"]),
    .target(name: "NanoChat"),
    .target(name: "MacroHarness", dependencies: ["MamaProtocol", "MacsSharedCore", "FXLog"]),
    .target(name: "MamaProtocol"),
    .target(name: "FXLog"),
    .target(name: "ShellMarks"),
    // test support for the drift suites (macOS only); no product, so no app links it
    .target(name: "FixtureOwner", path: "Tests/FixtureOwner"),
    .testTarget(name: "FixtureOwnerTests", dependencies: ["FixtureOwner"]),
    .target(
      name: "ShellMarksSwiftTerm",
      dependencies: [
        "ShellMarks",
        .product(name: "SwiftTerm", package: "SwiftTerm"),
      ]),
    .testTarget(name: "ShellMarksTests", dependencies: ["ShellMarks"]),
    .testTarget(
      name: "ShellMarksSwiftTermTests",
      dependencies: ["ShellMarksSwiftTerm", "ShellMarks"]),
    .testTarget(name: "MacsSharedCoreTests", dependencies: ["MacsSharedCore"]),
    .testTarget(
      name: "MacsSharedTests",
      dependencies: ["MacsShared", "MacsSharedCore", "MicroProtocol"]),
    .testTarget(
      name: "MacsSharedSwiftUITests",
      dependencies: ["MacsSharedSwiftUI", "MacsShared", "MacsSharedCore", "MicroProtocol"]),
    .testTarget(name: "MacsRemoteAPITests", dependencies: ["MacsRemoteAPI"]),
    .testTarget(
      name: "MicroProtocolTests",
      dependencies: ["MicroProtocol", "MacsSharedCore", "FixtureOwner"],
      resources: [.copy("Fixtures")]),
    .testTarget(
      name: "EditorCoreTests",
      dependencies: ["EditorCore", "MicroProtocol"]),
    .testTarget(name: "NanoChatTests", dependencies: ["NanoChat"]),
    .testTarget(
      name: "MacroHarnessTests",
      dependencies: ["MacroHarness", "MamaProtocol", "MacsSharedCore", "FixtureOwner"],
      resources: [.copy("Fixtures")]),
    .testTarget(
      name: "FXLogTests",
      dependencies: ["FXLog", "FixtureOwner"],
      resources: [.copy("Fixtures")]),
    .testTarget(
      name: "MamaProtocolTests",
      dependencies: ["MamaProtocol", "FixtureOwner"],
      resources: [.copy("Fixtures")]),
  ]
)
