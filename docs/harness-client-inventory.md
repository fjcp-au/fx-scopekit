# Harness client inventory

Code split D of the suite's code-split analysis (backlog item `20261115120428-code-split-d-harness-client`): what FXMacroscope (macs) and FXIsoscope (isos) still build or decode of the harness protocol themselves, instead of through `MacroHarness`, and the state each keeps above it. Taken on 2026-11-16 from macs `Sources/fx-macroscope/Harness/` and isos `FXIsoscope/Harness/`, `Model/` and `Intents/`; read only. Line numbers are as read that day and drift.

The goal of the split: neither app decodes a harness reply itself, and the session and conversation lists live in `MacroHarness`; only views and app-specific behaviour stay in the apps.


## What `MacroHarness` already types

- **Requests:** `list`, `start`, `attach`, `detach`, `stop`, `input`, `ping`, `share`, `unshare`, `microspaces`, `queue` (with editor context and shell), `unqueue`, `add-folder`, `remove-folder`, `push-register`, `push-unregister`, `focus`, `label`, `pause`, `restart-agent`, `stop-agent`, `decide`, `make-microspace`, `list-folders`, `relink`, `repair`, `scratch-*`, `list-dir`, `conversation-history`, `delete-conversation`, and since piece 1 `conversations` and `nominate`.
- **Replies and broadcasts:** every message of the protocol, as a `HarnessMessage` case; an unknown type is `.unknown`.
- **Typed calls on `HarnessClient`:** `listDir`, `conversationHistory`, and since piece 1 `conversations`, `nominate` and `deleteConversation`; the rest are `request(_:)` with the app switching on the reply (`send(_:reply:)` is internal since 4.0.0).
- **State:** none. `HarnessClient` numbers requests and matches replies; it keeps no session, conversation or folder list.


## Requests and replies the apps build or decode themselves

### Decoded by hand (a reply the app parses from its line)

| Where (app)                                                              | What                                                                                        | Why it is by hand                                                          | Piece      |
| ------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------- | ---------- |
| isos `Harness/HarnessConversations.swift`                                | the `conversations` request line and reply; `HarnessConversation` with its own `Decodable`  | "MacroHarness doesn't know the request yet"                                | 1 (done)   |
| isos `Harness/HarnessConnection.swift` `refreshConversations`            | sends that line through `transport.exchange`, not `client`                                  | same                                                                       | 1 (done)   |
| isos `Model/NotificationAnswer.swift:65`                                 | the `decided` and `error` replies of an Approve or Deny action, and the words for a refusal | the push action has no `HarnessClient`, only `exchange`                    | 2 (done)   |
| isos `Harness/PushWire.swift:34`                                         | the `decide` request as JSON text                                                           | same; `HarnessRequest.decide` exists since 2.1.0                           | 2 (done)   |
| isos `Harness/HarnessViewerWatch.swift:55`, `HarnessAgentWatch.swift:86` | a session's `event` payload read for the viewer-frame and shell-frame kinds                 | the payload is JSON text the app re-parses                                 | 3 (done)   |
| macs `HarnessFileSession.swift:103`, `HarnessMicaChannel.swift:117`      | the same viewer-frame and shell-frame reading                                               | same                                                                       | 3 (done)   |
| isos `HTTPHarnessTransport.swift:234-250`                                | the HTTP stream's `client` line, and the `hello` check                                      | transport-level framing, not a `HarnessMessage`                            | 6 (done)   |
| isos `Model/UsageLimits.swift:24`                                        | the `usage-limits` payload decoded again into the app's model                               | `HarnessMessage.usageLimits` carries the JSON text; the model is the app's | 5 (done)   |
| macs `WindowHarness.swift` `static func json(_:)`                        | JSON text built for a `start` payload and an `input`                                        | `HarnessRequest` takes the payload as text                                 | 3 or later |
| macs `WindowHarness.swift` `route(_:)`                                   | `usage-limits`: the payload decoded again with `MicaMessage`                                | `HarnessMessage.usageLimits` carries the JSON text                         | 5 (done)   |

### Sent outside `HarnessClient` (a raw line through `HarnessTransport.exchange`)

- isos `HarnessConnection.swift`:
  - `refreshList` and `finishList` send `HarnessRequest.list.wireLine(req:)` and decode with `HarnessMessage(line:)` themselves.
  - `microspaces()` does the same for `microspaces`.
  - `refreshConversations` sends the hand-built line above.
- isos `PushWire.swift` and `NotificationAnswer.swift`: the push actions, which run with no connection object.
- Cost: each of these repeats the `req` matching and the transport-failure branch that `HarnessClient.request` already has.

### Requests the apps do not use at all

- `nominate`: macs reads the nominated recipient from `config.local.toml` and `microspaces`' `recipient`/`nominated`; isos only shows them.
- `conversations`: macs lists conversations from disk (`AppModel`), which the phone can't; the two lists could come from one source once macs is willing to ask the harness, which is an app decision, not part of this split.


## State the apps keep

### Session list

| Concern                             | macs `WindowHarness`                                                               | isos `HarnessConnection`                                                                                         |
| ----------------------------------- | ---------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------- |
| The list                            | `registry: [HarnessSessionID: HarnessSessionInfo]`, from `list` and the broadcasts | `sessions: [HarnessSessionInfo]`, `summaries`, `statusSeen`                                                      |
| `list` racing the broadcasts        | `relist()` / `listed(_:)`: merges on arrival                                       | `listsInFlight` and `ListChanges`: what the broadcasts changed while a list was in flight is laid over the reply |
| A session the list hasn't confirmed | not kept                                                                           | `unconfirmed` / `confirm` / `replace`                                                                            |
| End of a session                    | `gone`, `forget`, `exitCode(_:code:)`                                              | `ending`, `handovers`, `pendingReplacement`                                                                      |
| Restart handover (`replaced_by`)    | `handOver`                                                                         | `handovers`, cleared when a new client's stream opens                                                            |
| Mail waiting                        | `mailWaiting: [MailWaitingKey: MailWaiting]`                                       | `mailWaiting: [HarnessMailKey: HarnessMailWaiting]`                                                              |
| Microspaces (`folders`)             | `folders: [URL]`, walked from the disk; `onMicrospacesChanged` triggers it again   | `folders`, `foldersChanged` (an older `microspaces` reply is dropped), `anonymous`                               |
| Usage limits                        | decoded in `route` with `MicaMessage`, handed to `AppModel`                        | `usageLimits`, newest per source, kept across reconnects                                                         |
| Watchers                            | one handle per attached session                                                    | `watches`, `terminals`, `viewers`, `onScreen`, `kept` (screens kept after closing)                               |

Both apps do the same four things (a list reply merged with the broadcasts, a session's end and its handover, mail waiting, the folders), by different code. The differences are real, not accidental:

- **isos is a remote client:** a stream that drops and resumes (`received`, `clientID`, `handovers` reset per client), a list that can arrive after the broadcasts it predates, and watchers kept alive for a screen that comes back.
- **macs owns the harness:** a child process on stdio that never reorders, and the Mac's own disk as the source of conversations and folders.

### Conversation list

| Concern          | macs                                   | isos                                                                                                                                       |
| ---------------- | -------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------ |
| Source           | the disk (`AppModel`), not the harness | `conversations` reply, kept as `conversations: [HarnessConversation]?`                                                                     |
| Refresh triggers | the model's own                        | on showing the list, pull to refresh, after `session-ended`, after a `session-updated` whose conversation changed (`conversationsChanged`) |
| Stale replies    | n/a                                    | `conversationsAsked`: only the latest reply counts                                                                                         |
| After a delete   | the model drops the row                | `deleteConversation` removes it from the list at once, remembers its stamp in `deletedConversations` until the next list                   |
| Type             | the model's own                        | `HarnessConversation` (now also in MacroHarness)                                                                                           |


## Proposed order of the pieces, smallest risk first

1. **Done in this piece:** `conversations` and `nominate` as `HarnessRequest` and `HarnessMessage` cases with a public `HarnessConversation`; `HarnessClient.conversations`, `nominate` and `deleteConversation` as typed calls. Additive: the apps' own copies keep working.
2. **Done in piece 2:** `HarnessClient.decide` with `HarnessDecideOutcome` and `HarnessDecideRefusal` (`Decide.swift`), and `send(_:reply:unreached:)`. isos replaces `PushWire.decideLine`, `NotificationAnswer.outcome` and `words` with them, and its `once` becomes a one-request `HarnessClient` transport (or keeps `once` and reads the body with `HarnessDecideOutcome(replyLine:)`). Originally: a typed outcome of a `decide` (`decided` or `error`, and the words for each refusal), so `PushWire` and `NotificationAnswer` stop building and decoding JSON. Small, one call site each, and the request type exists since 2.1.0.
3. **Done in piece 3:** `SessionFrame(payload:)` in `MicroProtocol` (`SessionFrame.swift`), not `MacroHarness`: the frames it returns are `MicroProtocol` types, and `MacroHarness` doesn't depend on that target. Cases `viewer(ViewerEvent)`, `editor(EditorEvent)`, `shell(ShellEvent)`, `shellSkipped(type:)` and `mica(String)`, plus `isViewFrame` and `isShellFrame`. The four hand parsers (`isViewFrame` in both apps, `shellFrame` in both) become one `switch`. Originally: one typed read of a session `event` payload for the viewer-frame and shell-frame kinds, so the four hand parsers (two per app) go. Pure functions on text, easy to test against the fixtures.
4. **Done in piece 4:** `HarnessConversationList` (`ConversationList.swift`): `items`, `refresh()`, the `sessionEnded()` and `sessionUpdated(conversationBefore:now:)` triggers, `delete(conversation:location:)`, `wasDeleted`, `inactive(excluding:)`, `lastActive` and `clear()`. isos replaces `conversations`, `conversationsAsked`, `deletedConversations` and `conversationsChanged` with it. Originally: a conversation-list model. The isos refresh rules (only the latest reply counts, the triggers, the delete bookkeeping) as one `@Sendable`-safe type in `MacroHarness` that an app observes. Needs piece 1 and an isos change; macs adopts it only if it wants the harness's list.
5. **Done in piece 5:** `HarnessMailBoard` (`mailWaiting`, with `HarnessMailKey` and `HarnessMailWaiting`, which isos and macs each define now) and `HarnessFolderList` with `HarnessClient.microspaces()` in `MacroHarness`; `UsageLimitsBoard` in `MicroProtocol` (isos's `MicaUsageLimits.merging` and `newest(across:)` become its `keep` and `newest(across:)`; `UsageMemory.remember` runs when `receive` or `keep` says the board changed). Originally: the small holders. `mailWaiting`, the folders (`microspaces` plus `microspaces-changed`, with the stale-reply drop) and `usageLimits` as models each app observes. Each is small; the three together remove most of the duplicated broadcast handling.
6. **Done in piece 6:** `HarnessClient.sessions()`, `pushRegister`, `pushUnregister` and `focus` (`Calls.swift`; `microspaces()` came with piece 5), and `HarnessStreamLine` for the HTTP stream's `client` line and `received` counting. isos's `finishList`, `microspaces()`, `PushWire` and `NotificationAnswer` go through `HarnessClient.request` (a one-shot client over the HTTP transport for the push actions), and `HTTPHarnessTransport` conforms to `HarnessTransport` and uses `HarnessStreamLine`; `exchange` can then go. Originally: `exchange` into the client. `list`, `microspaces` and the push actions go through `HarnessClient.request`, so the app keeps no raw-line path; the HTTP stream's `client` and `hello` framing moves into the transport. **Piece 6b, done (v3.7.0):** the rest of the requests as typed calls (`Requests.swift`), so no app builds a request line or reads a reply for them: `addFolder`, `removeFolder`, `makeMicrospace`, `relink`, `share`, `unshare`; `scratchNew`, `scratchMove` and `scratchTrash` (one outcome type, `HarnessScratchOutcome`, and `scratch(_:)` for an app that builds the request itself; a `scratch-refused` is a failure with its words, as an `error` is); `startSession`, `attachSession` (one `HarnessSessionStart`, `attached` telling a join from a start), `detach`, `stop`, `queue`, `unqueue`, `label` and `pause`. Input already had `sendInput(session:payload:)`, and `decide` and the rest are as before. Every call is a `Result` whose failure is `HarnessCallFailure`; there is no generic call that returns a `HarnessMessage`, since each request has the one reply an app reads. **Added in v3.9.0:** `folders(in:)`, the typed `list-folders` (isos's `listFolders(in:)` was the last raw send of it; `microspaces()` covers only the other list). **Added in v3.10.0:** `queue(session:text:editorContext:shell:)`, the two new parameters optional (macs's own extension that sent a raw `.queueWith` can go); with neither it sends the plain `queue`, so existing callers don't change. `send(_:reply:)` went internal in 4.0.0, and `HarnessRequest.queueWith` was folded into `.queue` then.
7. **Done in piece 7 (v3.8.0):** `HarnessSessionRegistry` (`SessionRegistry.swift`, `@MainActor @Observable` inside `#if canImport(Observation)`), the one merge of `list` and the broadcasts; the app feeds it `receive(_:)` (the `hello` and the four session broadcasts), `streamOpened(resumed:)` and `refresh()`, and reads `sessions`, `statusSeen`, `kinds`, `version`, `root`, `handovers`, `ending` and `listedSinceOpen`. What moves into it, and what stays app-side:

   | Item                                                                             | macs                                                                                 | isos                                                                                              |
   | -------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------- |
   | The sessions (`registry`; `sessions`, `summaries`)                               | moves: `sessions`, `info(_:)`, `summary(_:)`                                         | moves                                                                                             |
   | `gone`                                                                           | moves (`hasEnded(_:)`); the app's `gone` goes                                        | moves (isos had none: a list reply could bring an ended session back)                             |
   | `list` racing the broadcasts (`relist`, `token`; `listsInFlight`, `ListChanges`) | moves: `refresh()`; a reply after `reset()` drops                                    | moves: `streamOpened` and `refresh()`                                                             |
   | `statusSeen`, `statusDiffers`                                                    | moves (macs had none)                                                                | moves; `HarnessSessionSummary.statusDiffers` is public                                            |
   | `unconfirmed`, `confirm`, `replace`, `startedSince`                              | n/a (not kept)                                                                       | the check moves (`HarnessFirstList.confirms`); what it does to a watch stays                      |
   | `handovers` (`handOver`, `replacedBy`)                                           | the successor moves (`successor` on the event); opening the successor's window stays | moves (`handovers`, cleared when a new client's stream opens); `pendingReplacement` stays         |
   | `ending`                                                                         | the rundown timer stays; the set moves                                               | moves                                                                                             |
   | `hello`: `kinds`, `version`, `root`; `offersViewers`, `offersEditors`            | moves: `offers(_:)` (`offersViewers` is `offers("viewer")`)                          | moves                                                                                             |
   | Starts in flight (`starting`; `startsInFlight`, `heldTraffic`, `attachesHeld`)   | `starting` stays: it keys windows                                                    | moves: `beginStart`, `endStart`, `hold`, `takeHeld`, `discardHeld`, `adopt`; `attachesHeld` stays |
   | `handles`, `focusHandle`, `sentFocus`                                            | stays: windows and views                                                             | `watches`, `terminals`, `viewers`, `onScreen`, `kept` stay                                        |
   | `pendingRemovals`, `folders`                                                     | stays: folders are walked from the disk                                              | `folders` is `HarnessFolderList` (piece 5)                                                        |
   | `sharedPort`, `token` (the stream's own), `refusal`, `stderrTail`                | stays: the child process and sharing                                                 | n/a                                                                                               |
   | Mail waiting, usage limits                                                       | piece 5                                                                              | piece 5                                                                                           |

   The registry holds nothing keyed to a window or a view. What an app keeps by session id on top of it is its own; the events `receive` returns (`started`, `updated` with the conversation before, `ending` and `ended` with the session as held and the successor) tell it when to act. The old API stays. Originally: the merge of `list` with the broadcasts (`ListChanges`, `unconfirmed`, `gone`, the restart handover) as one type; the largest and riskiest piece, since it touches both apps' core and the `list` race, so it came last, after the holders had shown the shape of an observable model in `MacroHarness`.


Pieces 2 and 3 are independent and can go in either order; 4 and 5 need no ordering between them; 6 is easier after 4, 5 and 7 have moved the callers, but can go earlier if the push actions want it.
