# fx-scopekit

The Swift packages the fx-agents suite's scopes share: FXMacroscope (macOS) and FXIsoscope (iOS) both build against them.


## Building and testing

- **Needs:** macOS 27 and Xcode 27 (Swift tools version 6.4)
- **Build and test:** `swift build --build-tests`, then `swift test --skip-build`
- **iOS type-check:** `scripts/typecheck-ios`
- **iOS simulator build:** `xcodebuild -scheme MacsSharedSwiftUI -destination 'generic/platform=iOS Simulator' build`
- **On GitHub:** the `ci` workflow runs these steps; start it by hand (`workflow_dispatch`)
- **The agents' scripts:** `swift-build` and `swift-test` wait for the GitHub run of the pushed commit and print the end of a failure's log
  - they refuse uncommitted or unpushed work, and a `filter` or `skip-build` (the run is the whole suite)
  - `local` true runs on the Mac instead, in a build-queue slot, and needs `item`
  - `--runner` is for a workflow step that wants it (`ci.yml` runs `swift` directly): no slot, refused unless `GITHUB_ACTIONS` is true; it is not in the tools' front matter, so no tool call sets it
  - the GitHub helper can dispatch a tag on origin that points at `HEAD`, pass a `suite` input, and download a run's artifacts (131309, for macs's copy of it)
- **Fixture owners:** the workflow checks out fx-microprotocol, fx-microharness and fx-macromail beside this repo, for the fixture drift tests, and needs the `SIBLINGS_READ_TOKEN` secret to read them
- **Licence:** MIT, see `LICENSE`


## How the apps use it

- Each app depends on a **tagged release** of this repo, never on a live checkout: an app's build can't break because someone is mid-edit here, and the packages, FXMacroscope and FXIsoscope can be worked on in parallel.
- To move an app to a new version, bump its pin: in the app's `Package.swift` (FXMacroscope) or XcodeGen `project.yml` (FXIsoscope), change the dependency on this repo to the new exact version, e.g.

  ```swift
  .package(url: "../fx-scopekit", exact: "1.0.0")   // the checkout beside the app
  ```

  The pin is by tag against the local git checkout (SwiftPM and Xcode resolve it as a source-control dependency; `Package.resolved` pins the tag's revision and holds while HEAD moves on), so a build needs no network. The version named must be a tag that exists here, or resolution fails.

- The packages arrived from fx-macroscope's `Packages/` (15 Nov 2026) **with their history**, merged in as one root package. fx-macroscope's own docs still tell the packages' story up to that day; this repo's `docs/` take over from here.
- A public API changes **additively only**, within a major: the apps switch versions with no code changes beyond the version number. A breaking change is a major bump, agreed with arch first. Both apps run on the user's devices, at their own pinned versions.
- After a change: test on macOS (`swift-build`, `swift-test` (reported scripts; they wait for the GitHub run, or with `local` true use a build-queue slot and need `item`)), type-check for iOS (`scripts/typecheck-ios`), build `MacsSharedSwiftUI` for the iOS simulator (`xcodebuild -scheme MacsSharedSwiftUI -destination 'generic/platform=iOS Simulator' build`; part of every release that touches MacsShared or MacsSharedSwiftUI, as `swift test` on the Mac never shows an iOS-only break), build fx-isoscope if the change touches its screens' contracts (MacsShared, MacsRemoteAPI), then commit, tag `vX.Y.Z` and push with tags. The apps move their pins when they're ready.


## The libraries

One package at the repo's root; the libraries are the products the apps import. The first ones have the same names and APIs they had as separate packages under fx-macroscope's `Packages/`:

| Library               | What it is                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  |
| --------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `MacsShared`          | The presentation's data and logic both screens share: the markdown parser and its blocks, the transcript's row models, the viewer's web rules. No SwiftUI since 9.0.0; on swift-markdown; depends on MacsSharedCore and MicroProtocol.                                                                                                                                                                                                                                                                                                                      |
| `MacsSharedSwiftUI`   | The SwiftUI views both screens share: the transcript rows (tool rows, notices, markdown answers and documents), the spinner and running mark, the cache countdown, the cumulative filter bar, the agent progress bar. Re-exports MacsShared one way: a file that draws a view imports this module.                                                                                                                                                                                                                                                          |
| `MacsSharedCore`      | MacsShared's Foundation-only half: the tool-call attention enum, the spinner physics, the session status kinds, the working directory's form and tree, the transcript's lines and style, the approval choices, the usage rows, pacing, the place, `UntrustedText`, the filter bar's snap. No dependencies.                                                                                                                                                                                                                                                  |
| `MacsRemoteAPI`       | The pairing link and the transcript's wire shapes the Mac app and the iPhone app share. Foundation only.                                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| `MicroProtocol`       | MICA's `--serve` protocol as the Mac speaks it: the wire types, line framing, the process client (`MicaSession`), the transcript a protocol session draws. Foundation only; depends on MacsSharedCore.                                                                                                                                                                                                                                                                                                                                                      |
| `EditorCore`          | What an editor is, apart from drawing it, for the Mac and the phone: find and replace (`EditorFind`, its `SharedFind` seam for the system find text), places and go to line (`EditorPlaces`, `EditorJump`, `EditorCaret`), the text edits, the line endings and invisibles (`EditorVisuals`), the language table (`EditorLanguage`), the banner and status words (`EditorBanner`, `EditorPresentation`), the merge choices and the routing of a file to an editor or a viewer (`EditorRouting`), the file-link rule (`FileLinks`). Foundation and Observation only; depends on MicroProtocol. |
| `NanoChat`            | What a nanoagent's chat is, with no UI: provider clients behind one protocol (`NanoProviderClient`: send a conversation, get a stream of events; list models) for the Anthropic Messages API and OpenAI-compatible chat completions, both streaming, with an injectable transport (`NanoTransport`); errors in plain categories (`NanoError`); a conversation store of one JSON file each (`NanoStore`). The key is passed in at call time and never stored or shown. Foundation only; depends on nothing.                                                  |
| `MacroHarness`        | fx-macroharness's protocol as a client speaks it: the wire types, the transport-free client, the stdio transport (`HarnessProcess`), the HTTP transport (`HTTPHarnessTransport`, with `retarget`) and the re-attach (`HarnessReattach`), and the models on them (conversation list, session registry, resume queue, workers, mail board, audit trail). Foundation only; depends on MamaProtocol and MacsSharedCore.                                                                                                                                         |
| `MamaProtocol`        | fx-macromail's mover protocol as the Mac speaks it: the wire types, the process client (`MacromailSession`), the state a window's Macromail pane shows. Foundation only.                                                                                                                                                                                                                                                                                                                                                                                    |
| `FXLog`               | The suite's plain logs: the line (`LogLine`), the levels (`LogLevel`), the file names (`LogFileStamp`) and the shared writer (`LogWriter`: `current.log`, rotation at midnight or 10 MiB, 30 days unless `KEEP-SINCE` holds them). Foundation only, no dependencies; tested against a copy of mitp's fixture.                                                                                                                                                                                                                                                                              |
| `ShellMarks`          | What a folder session's shell output is, row by row: the OSC 7717 kind and `sent` marks (`ShellMark`, `ShellMark.parseWire`), the row tagger `ShellRowKinds` (`receive(payload:)`, `sync()`, `isDimmed(visibleRow:)`, `item(visibleRow:)`, `willResize()`/`didResize()`) over the small `ShellGrid` protocol, and the dimming decision for a filtered `run-shell`'s lines the model was not sent. Foundation only; the drawing stays in each app.                                                                                                           |
| `ShellMarksSwiftTerm` | The adapter that feeds `ShellRowKinds` from SwiftTerm's `Terminal`: `ShellRowKinds.attach(to:)` registers the OSC 7717 handler and returns the tagger (`SwiftTermGrid` is the `ShellGrid`). A product of its own, depending on SwiftTerm (exact 1.99.0, as both apps pin it), so a consumer of the other products never builds SwiftTerm.                                                                                                                                                                                                                   |

Sources live under `Sources/<Name>/`, tests under `Tests/<Name>Tests/`.


## Detailed documentation

- **The designs:** [Functional design](docs/functional-design.md) and [Technical design](docs/technical-design.md), carried on from what fx-macroscope's docs said about these packages.
- The backlog is the suite's, in fx-agents-arch's `docs/product-backlog/` (items tagged `[scki]`); send new items and changes to `arch` by macromail.
- The suite's checkout layout and conventions: fx-agents' top-level README.

- Agent folders (`*.agent/`, `z_archive/`) are git-ignored: the sandbox refuses to create `*.agent` directories, so a tracked one stops SwiftPM checking this package out inside it.
