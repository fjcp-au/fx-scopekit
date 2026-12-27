# The phone's editor: design draft

A draft for arch (mail 20261119065504-arch-scki), written by `scki` on 2026-11-19 from a read-only look at FXMacroscope's editor (`MacsEditor/`, `HarnessEditor.swift`, `EditorViews.swift`, `AppModel+Editors.swift`), fx-microprotocol's `docs/editor-protocol.md` and `docs/editor-context.md`, and FXIsoscope's viewer handling (`HarnessViewerWatch.swift`, `HarnessViewerScreen.swift`). Nothing is built; every claim about code is from reading it, and the places where that isn't enough are marked **to check**.


## Summary

- **Most of the shared part exists already.** The protocol model, the session state machine, the writer's queue, take-over, the merge model and the editor-context positions are in scopekit's `MicroProtocol` today (`Editor.swift`, `EditorDocument.swift`, `EditorContext.swift`), written for exactly this ("the Mac's, and the phone's when it gets an editor"). The phone's watch can feed an `EditorDocument` as it feeds a `ViewerDocument` now; what it lacks is the screen
- **What is left to move is small and plain Foundation:** find's engine, places, the visualisation's counting, the text edits (indent, newline), the language table, the merge's choices, and the words for the states. One new scopekit library holds them
- **What stays per platform:** the text view and everything drawn on it. The Mac's is an `NSViewRepresentable` over STTextView with Neon; the phone's is its own, over STTextView on iOS if a spike says it works, else UIKit's text view
- **Recommended first version:** a reader's editor (live, highlighted, find, go to line, Take Over), then a writer's (typing, saving, a plain merge choice), with the side-by-side merge and the visualisation's drawing later
- **Wrap:** on for the phone, always; the Mac's no-wrap choice (1.136.0, the user's of 17 Nov) is about code at a desk width and doesn't carry to a 390-point screen


## What is shared already

Nothing here needs moving; the phone adopts it as it is.

| Where (scopekit `MicroProtocol`)                             | What it is                                                                                                                                                                   |
| ------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `Editor`, `EditorEvent`, `EditorInput`                       | every frame down and up, the start payload, `wireLine`                                                                                                                       |
| `EditorState`, `EditorRole`, `EditorOrigin`, `EditorRefusal` | the states (with `editable` and `offersViewer`), the roles, the origins                                                                                                      |
| `EditorChange`, `EditorSpan`, `EditorDifference`             | changes and spans in UTF-16 offsets                                                                                                                                          |
| `EditorAssembly`, the chunk types                            | puts a text's and a merge's chunks together                                                                                                                                  |
| `EditorMerge` with `Choice` and `merged(yours:choices:)`     | the merge's model and the merged text; **the diff is not code to move:** the editor process works the differences out once and sends them, so every view shows the same ones |
| `EditorDocument`                                             | the front end's whole state machine: role, `canEdit`, the writer's unconfirmed steps, resync, `take`, `edit`, `select`, `save`, `takeOver`, `resolve`, `refresh`, the hooks  |
| `EditorContext`, `EditorContext.Position`                    | the message's editor context and offset-to-line-and-column                                                                                                                   |
| `SessionFrame.editor`                                        | the harness's frames sorted by kind; the phone's watch drops it today (`case .editor: break`)                                                                                |

- **The Mac's glue is thin:** `HarnessEditor` (75 lines) wires `document.send` to the session's input, asks for the text (`editor-refresh`) when it joined an editor already running or when nothing has come a second after it started one, and hands each frame to `document.take`. `HarnessViewerWatch` on the phone is the same shape, so the phone's `HarnessEditorWatch` is a near copy of it with `EditorDocument` in the viewer's place
- **Gap closed in `EditorDocument` (steps 1 and 2):** a role that turns to `reader` while steps wait unconfirmed resyncs, as a change from elsewhere does (shipped in 6.5.0, with tests); `lostEdits` says when typed steps were dropped, for the strip's "Your last edit wasn't kept" (6.7.0, with tests), and `resume()` sends the unconfirmed steps again after a reconnect


## What moves into scopekit

A new library, **`EditorCore`** (Foundation and Observation only; macOS 27 and iOS 27 like the rest; no AppKit, UIKit or SwiftUI). It sits beside `MacsSharedCore`. The Mac's types are `package` today, so each becomes `public` on the move.

| Type (macs file)                                                         | Platform-free?                                              | Goes to scopekit as                                                                                                                                   |
| ------------------------------------------------------------------------ | ----------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------- |
| `EditorFindOptions`, `EditorFindError`, `EditorFindEngine` (Find)        | yes (`NSRegularExpression`, `NSRange`)                      | as they are                                                                                                                                           |
| `EditorReplacement` (Find)                                               | yes                                                         | as it is                                                                                                                                              |
| `EditorFind`, the observable (Find)                                      | all but the system find pasteboard (`NSPasteboard`)         | the same, with the pasteboard behind a small `shared` get-and-set pair the app passes in; the phone passes none (iOS has no find pasteboard)          |
| `EditorPlace`, `EditorPlaces`, `EditorPlaces.Position` (Places)          | yes                                                         | as they are: go to line, `path:42:17`, `path#L42-L50`, line starts, the header's `Ln 42, Col 17`                                                      |
| `EditorJump` (PlaceViews)                                                | the model probably; its file imports AppKit                 | the model alone, its views staying (**to check** what the file holds besides)                                                                         |
| `EditorLineEnding`, `EditorEndings`, `EditorVisualMark`, `EditorVisuals` | yes (the file says "pure")                                  | as they are: the counting and the marks' places; drawing them stays per platform                                                                      |
| `EditorTextEdits` (indent, outdent, tab, newline, line cut and paste)    | yes                                                         | as it is                                                                                                                                              |
| `EditorLanguage` (TextComponent)                                         | the enum and `init?(path:)` yes; `treeSitter` is Neon's     | the enum and the path table; the app maps it to its grammar                                                                                           |
| `EditorMergeChoices` (EditorViews)                                       | yes (`@Observable`, no view types)                          | as it is                                                                                                                                              |
| `EditorBanner` (EditorViews)                                             | the cases, texts and rule; `symbol` is a name, not an image | the cases, words and symbol names; the strip that draws them stays per app                                                                            |
| `EditorPresentation` (EditorViews)                                       | yes, but calls the app's own `ViewerPresentation.size`      | the status and notice words; the size formatter is passed in or moved too (both apps have a `ViewerPresentation`, which looks the same: **to check**) |
| `EditorRouting.isText` (AppModel+Editors)                                | yes (`UTType`)                                              | as it is: which files get an editor's row and which a viewer's; the phone needs the same answer                                                       |

- **Moves with its tests:** `Tests/MacsEditorTests/` holds the engine's, places', visuals' and edits' tests; they move to a scopekit test target and need no change but `@testable` for `public`
- **Stays in macs, AppKit:** `EditorTextComponent` (the coordinator, STTextView, `EditorTextView`, the scroll view, the find ticks, the tint layers, the visuals view), `EditorPeers` (several views on one document and one undo history: the phone has one view), `EditorCommands` (menus), `EditorAppearance`, `EditorFindViews`, `EditorPlaceViews`, `EditorPaneView`, `EditorMergeView`, `EditorBannerView`
- **Syntax highlighting is not shared code.** It is STTextView's Neon plugin and the tree-sitter grammars, in the app's target. Putting them in scopekit would make every app that links it pay in size and build time for grammars most never use, and STTextView is GPL v3 or commercial: a licence a shared package shouldn't impose. scopekit shares the language table and the *meaning* of the theme (which token kinds are coloured, in `Theme`'s terms); each app builds the colours
- **No behaviour change on the Mac:** step 2 below is a move with the same tests green, the pin moved, and nothing visible


## The phone's text view

The one real unknown, and the first thing to spike.

- **STTextView on iOS** is what the editor design's table already counted on ("runs on iOS too, for the phone's editor later") and `STTextView-Plugin-Neon` declares iOS 16 in its manifest. If it works, the phone gets the Mac's highlighting and line numbers with the same grammars, and the document's hooks (`onChanges`, `onReplaced`, `onConversationChanges`, `onConversationSelection`) are applied to it as the Mac's coordinator applies them
- **To check in the spike, on a device:**
  - a SwiftUI host over a `UIViewRepresentable` with Neon attached (an open Neon issue reports trouble in SwiftUI on iOS, [#13](https://github.com/krzyzanowskim/STTextView-Plugin-Neon/issues/13))
  - applying a change in place keeps the cursor and scroll, as the Mac's does
  - soft wrap with line numbers
  - the selection handles, the keyboard and the find interaction
  - the 5 MiB cap's worst case (a file near the cap) on memory
  - the app's size and licence (isos is a personal-use app, the same stance as the Mac's)
- **The fallback is `UITextView` (TextKit 2) with no highlighting** in a first version: the document, the find, the merge and the role handling don't depend on which view draws the text, so the choice can move later without touching them. Highlighting could then come with a smaller, own tree-sitter binding. Prefer the spike's answer to guessing
- **One component, two sizes:** the same `UIViewRepresentable` serves the phone and the iPad; the screen around it changes, not the view


## What the phone gets, and what waits

The editor design's direction is conversational UI first: as few visible controls as possible. On a phone that is also what the screen can hold, and the agent is one tap away to ask for anything the screen lacks.

| Feature (the Mac)                                  | Phone, first version                                          | Why                                                                                                                                                 |
| -------------------------------------------------- | ------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------- |
| The text, highlighted, line numbers, current line  | **yes**                                                       | the point of the screen; line numbers are what "go to line" and an agent's `path:42` link refer to                                                  |
| Following the file live (disk, conversation edits) | **yes**                                                       | free from `EditorDocument`; the cursor and scroll stay put                                                                                          |
| Reader's view and Take Over                        | **yes**                                                       | how the phone joins an editor open on the Mac                                                                                                       |
| Typing, autosave, the status (Edited, Saved)       | **yes, in the second release**                                | needs the writer's role and the unconfirmed queue's care on a flaky connection                                                                      |
| Go to line (⌘J)                                    | **yes**                                                       | cheap (`EditorPlaces.parseJump`); a button in the navigation bar's menu, a one-field bar; a link `path:42` opens there                              |
| Find                                               | **yes: query, "3 of 17", previous and next, match case**      | reading is mostly finding; regex and whole word behind a second tap, **replace waits** (a writer's, and a small keyboard's work)                    |
| Where the caret is (`Ln 42, Col 17`)               | **yes**, in the status line                                   | cheap from `EditorPlaces.Position`                                                                                                                  |
| The visualisation: the line-ending note            | **yes**, in the header as the Mac's (`CRLF`, `Mixed LF/CRLF`) | text only; it matters before a writer saves                                                                                                         |
| The visualisation: tab arrows, marked line endings | waits                                                         | drawing over the text; a first version shows the header's note                                                                                      |
| The visualisation: the invisible characters' bars  | **second release**                                            | a safety feature (a zero-width space in a command); worth having before the phone writes much                                                       |
| The merge view, side by side                       | waits (the iPad's, below)                                     | two columns of text don't fit a phone's width                                                                                                       |
| A merge, resolved plainly                          | **yes, in the second release**                                | a writer on a phone must be able to leave a merge: **Keep Mine** and **Take Disk's** (`resolveAll`), the choice asked with the file's modified time |
| A merge, difference by difference                  | third release                                                 | stacked (below), with `EditorMergeChoices`                                                                                                          |
| Indent, outdent, transformations, line cut         | waits (a hardware keyboard's, the iPad's)                     | no Tab key on the soft keyboard; **auto-indent on Return** (`EditorTextEdits.newline`) is the one worth taking at once                              |
| Several windows on one document                    | no                                                            | the phone has one view; `EditorPeers` stays on the Mac                                                                                              |
| An editor chip on a message (`editor_context`)     | **yes, in the second release**                                | a message sent while an editor is open carries its selection (`EditorContext`), as the Mac's does; today the phone "never sends one"                |


### The merge on a small screen

A merge waits for the writer. On the phone it is a stack, not columns:

- one difference at a time, with "Difference 2 of 5" and previous and next, as the Mac's bar
- under it two cards, **Mine** and **On disk, 14:03**, the differing lines of each in the text's font, the chosen one tinted green and the other red (the Mac's tints)
- **Keep Mine** and **Take Disk's** per difference, then **Done** (`document.resolve(choices)`), and **Keep All Mine** and **Take All from Disk** in the menu
- a reader sees "The writer is merging" (the Mac's `readerMerging` banner), and nothing else changes


### Opening an editor

- **From the file list:** a text file's row opens the editor, as `EditorRouting.opensInEditor` says on the Mac; today the phone lists an editor greyed out with "Open on the Mac", and "Opened an editor: …" opens a viewer. Both open the editor, and the viewer stays for what isn't text (images, PDFs, Markdown, HTML, SVG), and as the screen for a file the editor refuses (`not-text`, `too-large`: `state.offersViewer`)
- **The start:** `HarnessClient.startSession(kind: editor, location:, payload: Editor.startPayload(path:))`; the harness joins an editor already open on that file instead of starting a second
- **Closing:** as the viewer's screen does it, the phone never sends `stop` just by leaving the screen: the editor stays open in the harness, and only an explicit Close ends it for every watcher (the harness saves first). With a merge waiting, Close asks first, as the Mac's does


## Writer and reader

The harness decides the roles and tells each watcher its own (`editor-role`); one writer at a time.

- **The phone joins an editor open on the Mac as a reader.** It shows the text live, read only, with a quiet strip: "Another device or window is editing this file: this view is read only" (decided 2026-11-19; the Mac's strip says "Another window is editing this file" today, and changes in step 3) and a **Take Over** button in the navigation bar
- **Take Over:** one tap, no confirmation (the old writer's edits are saved first by the harness, so nothing is lost, and taking back is one tap on the Mac). The role changes on `editor-role`; the phone turns the text editable, raises the keyboard at the last selection, and the status reads Edited and Saved as the Mac's does
- **The Mac meanwhile:** its pane turns read only, the same strip, and its own Take Over. Nothing needs saying on the Mac beyond that
- **Handing back is the Mac's Take Over** (there is no hand-back frame, and none is needed). The phone gets `editor-role reader`: the keyboard goes down, the strip returns, the selection stays, and a quiet line in the status says "The Mac took over" for a moment
- **If the phone started the editor** (a file opened from the phone with no editor open on the Mac) it is the writer from the first frame: no Take Over until someone else takes over
- **Edits in flight at a hand-over:** the harness stops passing the old writer's frames before it saves, so a step typed in that instant may be dropped. The document must treat a change to `reader` with unconfirmed steps as out of step and ask for the text again (done in `EditorDocument`); the phone then shows the process's text, and what was typed in that second is lost. Rare, and the same on the Mac; say so in the strip ("Your last edit wasn't kept", on `EditorDocument.lostEdits`, cleared with `acknowledgeLostEdits()`) rather than lose it silently
- **A phone that goes away** (backgrounded, locked, no signal) drops its connection. Decided by arch on 2026-11-19 (maha confirms the harness side when it builds):
  - **Within the harness's watcher grace** (the phone's is two hours) the phone keeps the writer role, and on resuming it resends its unconfirmed steps
  - **Once the grace lapses** the harness saves and passes the role to the next session in the writer queue, as when a Mac window closes
  - **If nobody is queued** the file has no writer until someone takes over
  - **The phone's side:** when it resumes after the grace it joins again as it joined first; a stale `generation` is resynced by `editor-refresh`, and if its role went elsewhere it shows the reader's strip
- **Resending on resume (6.7.0):** `EditorDocument` keeps each unconfirmed step's changes beside its base revision, and `resume()` (called when the phone's `attached` for the session it holds arrives) sends them again, in order, each against its own base. The process confirms them as usual. A step it refuses (`stale`, say the process had moved on) takes the document's usual path: it resyncs and `lostEdits` is set. A step the process had in fact applied before the connection dropped is refused the same way, but the content that follows equals the local text (which still has the step in it), so `lostEdits` stays clear: it is settled when the content arrives, and is set only if that content differs from the local text (or the process holds no text). While the document is already out of step, `resume()` asks for the text again instead
- **Resuming:** an `attached` for a session the phone already holds, with its text and role, asks for nothing, as the viewer's watch does; one it has missed frames of resyncs by `editor-refresh`, whose `editor-refreshed` ends the answer
- **Typing on a weak connection:** the writer applies its edits at once and sends each against the revision it expects; a refused step (`stale`) resyncs, the document's own rule. The phone adds only the status: "Not saved" when `state` is `save-failed` or when the connection is down with steps waiting, never a bare "Saved" it can't know


## Wrap

The Mac's lines never wrap (the user, 17 Nov; 1.136.0): the text container is as wide as the longest line and the text scrolls sideways. A phone can't do that well: a column of about 40 characters scrolls sideways more than it reads.

- **Recommend: soft wrap on, always, on the phone and the iPad** (for code too: a wrapped line is a smaller evil than a horizontal pan on a 390-point screen), with the continuation rows **indented and marked in the gutter** (the editor design already says so: "a soft-wrapped line's continuation rows indented and marked in the gutter"), line numbers counting logical lines. Prose (`.md`, `.txt`, no extension) reads best with no other change
- **Offer the choice where it costs nothing:** a **Wrap** toggle in the navigation bar's menu, on by default, remembered per file *kind* (prose or code), not per file. A code file's no-wrap on a phone is a pan, so a first version may leave the toggle out and wrap always
- **Offsets are unaffected:** wrapping is the view's; every offset on the wire, in `EditorPlaces` and in `EditorContext` counts logical lines and UTF-16 units, so a selection means the same on the Mac and the phone
- **To check:** wrap's cost on a large file in STTextView on iOS, and whether the Mac's own wrap could follow (the code is there, since "no soft wrap" was a deliberate setting at `EditorTextBuilder.make`): that is a choice for macs's agent, not this document


## iPad

The same view with more room; the same document, the same watch.

- **The text** fills the detail column of the split layout the iPad already has, beside the sidebar's tree and the file's conversation (the file session's transcript, as the viewer screen's `FilePane` switch has it on the phone); the transcript can sit beside the text on a wide iPad, which is where the conversational UI comes into its own
- **The merge is side by side, as the Mac's:** Yours and On disk, the differences tinted, the bar of previous, next, Mine, Disk's and Done. The columns come from the same `EditorMergeChoices`; the stacked view is the compact size class's. SwiftUI's size class chooses, not the device
- **A hardware keyboard** gets what the soft one lacks: Tab and ⇧Tab (`EditorTextEdits.indent` and `outdent`), ⌘F, ⌘G, ⌘J, ⌘S, ⌘Z; the key commands are menu items of the iPad's menu bar, one place to add them
- **Find** keeps the phone's bar, with replace on a wide screen (a hardware keyboard), as the Mac's two-row bar
- **The visualisation** (tab arrows, marked line endings, invisible bars) comes at this size first, since drawing over the text is the part the phone leaves out


## Steps

The dependencies decide the order: the spike and the shared library don't wait on each other, and macs's move must land before the phone's screen takes the same code, so the two never differ.

| Step | Who  | What                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    | Depends on    |
| ---- | ---- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------- |
| 1    | scki | **The shared library** `EditorCore`: find, places, visuals, text edits, language table, merge choices, banner and presentation words; moved with their tests; `public`; a release (the next minor, additive); `typecheck-ios`                                                                                                                                                                                                                                                           | nothing       |
| 2    | scki | **`EditorDocument` hardening:** a role that turns to `reader` with unconfirmed steps; tests for it; the `SessionFrame` and the harness's `editor` kind's use on a phone (a `HarnessKind.editor` start call as the viewer's; the same release as step 1 or a patch). Done (6.7.0): `lostEdits`, `HarnessSessionRegistry.offersEditors`; the start call is `client.startSession(kind: HarnessKind.editor, location:, payload: Editor.startPayload(path:))`, in the app as the viewer's is | nothing       |
| 3    | macs | **Moves onto it, no behaviour change:** pin the release; delete its own copies and import them from `EditorCore`; its tests green; one word changed on the way (the reader's strip: "Another window or device is editing this file")                                                                                                                                                                                                                                                    | step 1        |
| 4    | isos | **The spike:** STTextView and Neon on an iPhone and an iPad, in a throwaway screen: highlight, apply a change in place, wrap, line numbers, the cap's worst case; the answer is a note to arch (go, or the fallback view)                                                                                                                                                                                                                                                               | nothing       |
| 5    | isos | **The reader's editor** (first release): `HarnessEditorWatch`, the editor's row and screen replacing the greyed "Open on the Mac", highlighted text, find, go to line, line-ending note, Take Over (a button that works, the keyboard not yet), the notices for refused, not text and too large with the viewer offered                                                                                                                                                                 | steps 1, 2, 4 |
| 6    | isos | **The writer's editor** (second release): typing, the status, autosave's marks, Take Over's keyboard, the plain merge choice, the invisible-characters' bars, auto-indent on Return, the editor chip on a message                                                                                                                                                                                                                                                                       | step 5        |
| 7    | isos | **The merge view and the iPad:** the stacked merge, the side-by-side merge, hardware-keyboard commands, the visualisation's drawing, find's replace                                                                                                                                                                                                                                                                                                                                     | step 6        |
| 8    | arch | **Questions to settle** (below), and the wording of the Mac's reader strip                                                                                                                                                                                                                                                                                                                                                                                                              | before 5      |

- **Steps 1 and 2 are one scopekit release,** a new minor, additive within the major; macs and isos each move their pin when arch says
- **Step 3 can lag.** The phone's screen needs only step 1's release. But macs should move before the phone's find, places and merge words diverge from the Mac's, so steps 3 and 5 are best in the same weeks
- **isos does not wait for macs.** Both pin the same release; the code they share is the library's, not either app's


## Settled questions (arch, 2026-11-19)

- **STTextView's licence and the phone:** GPL v3 on the phone is fine, the Mac's stance ("GPL v3, fine for the user for now", the comment in `EditorTextComponent.swift`). FXIsoscope is installed only on the user's phones (ad-hoc and over the air), never through TestFlight or the App Store, so nothing is distributed. **The question comes back before any store distribution**
- **Wrap for the Mac:** not this work; the phone's wrap is a decision for this screen, and whether the Mac's prose files should wrap too is macs's and the user's
- **`HarnessKind.editor` on the phone and old hubs:** the editor kind is offered only where the harness's `hello` kinds list it, so an older hub keeps the greyed "Open on the Mac" row. The check is shared: `HarnessSessionRegistry.offersEditors` (and `offersViewers`), fed by `receive(_:)` on the `hello`


## Out of scope

- A second writer at once (collaborative editing), as the editor design's out-of-scope list
- Creating, renaming, moving or deleting files, converting encodings or line endings: asked of the file's agent
- A terminal or shells beside the text: the file session's existing Transcript and Shells halves stay as they are
