import Foundation

/// The editor protocol (fx-microprotocol 1.84.0, its `docs/editor-protocol.md` and
/// `crates/microprotocol/src/editor.rs`): the frames of the macro harness's `editor`
/// session kind. An editor session is a text editor on one file, for the human: a
/// sandboxed process holds the text, applies the writer's edits, saves and watches the
/// file; the harness relays the frames untouched and decides which watcher writes.
///
/// The text on the wire is UTF-8 with `\n` line ends; offsets are UTF-16 code units, as
/// `NSString` counts them. Additive, as every wire here: a frame type this build doesn't
/// know decodes as `unknown`, and a field it doesn't know is ignored.
public enum Editor {
  /// The session kind, as the harness's `hello.kinds` and `start` name it.
  public static let kind = "editor"
  /// How much UTF-8 one chunk of a whole text holds at most (`editor::CHUNK_BYTES`).
  public static let chunkBytes = 1024 * 1024
  /// A larger file isn't opened (`editor::SIZE_CAP_BYTES`).
  public static let sizeCapBytes = 5 * 1024 * 1024
  /// How long the process waits after the last edit before it saves.
  public static let autosaveDelay: Duration = .seconds(1)

  /// An editor session's start payload (`{path}`, as JSON text): the file, relative to
  /// the start's location, `/`-separated.
  public static func startPayload(path: String) -> String {
    EditorInput.json(["path": path])
  }

  /// `text` in chunks of at most `limit` bytes of UTF-8, never splitting a character;
  /// an empty text is one empty chunk (`editor::chunks`).
  public static func chunks(_ text: String, limit: Int = chunkBytes) -> [String] {
    var chunks: [String] = []
    var current = ""
    var bytes = 0
    for character in text {
      let size = character.utf8.count
      if bytes + size > limit, !current.isEmpty {
        chunks.append(current)
        current = ""
        bytes = 0
      }
      current.append(character)
      bytes += size
    }
    chunks.append(current)
    return chunks
  }
}

/// What the editor can do now (`editor-state`'s `state`). A state newer than this
/// build reads as `error`.
public enum EditorState: String, Equatable, Hashable, Sendable {
  /// Editing, saving and watching as usual.
  case ok
  /// No such file (removed, or never there); with a text held, a save writes it back.
  case missing
  /// The `[toolbox]` rules refuse to let it be read.
  case refused
  /// Shown, but the rules don't let the microspace's AI write it.
  case readOnly = "read-only"
  /// Not UTF-8 text: offer a viewer.
  case notText = "not-text"
  /// Over the 5 MiB cap: offer a viewer.
  case tooLarge = "too-large"
  /// Changed on disk while edits waited: a merge waits, autosave paused.
  case merging
  /// The last save failed; the edits are kept, and the next edit or save tries again.
  case saveFailed = "save-failed"
  /// Anything else.
  case error

  public init(wire: String?) {
    self = wire.flatMap(EditorState.init(rawValue:)) ?? .error
  }

  /// Whether an `editor-edit` is applied in this state (`State::editable`).
  public var editable: Bool { self == .ok || self == .missing || self == .saveFailed }

  /// A file this editor can't show at all: a viewer is offered instead.
  public var offersViewer: Bool { self == .notText || self == .tooLarge }
}

/// Whether this watcher writes (`editor-role`, the harness's own). An unknown role
/// reads as `reader`.
public enum EditorRole: String, Equatable, Hashable, Sendable {
  case writer
  case reader

  public init(wire: String?) {
    self = wire == "writer" ? .writer : .reader
  }
}

/// Where a step of edits (or a selection) came from (`editor-changes`'s and
/// `editor-selection`'s `origin`). An unknown origin reads as `disk`: not the writer's.
public enum EditorOrigin: String, Equatable, Hashable, Sendable {
  case writer
  case disk
  /// The file's conversation's (fx-microprotocol 1.94.0, `docs/file-sessions.md`): taken
  /// in as a change from disk is.
  case conversation

  public init(wire: String?) {
    self = wire.flatMap(EditorOrigin.init(rawValue:)) ?? .disk
  }
}

/// Why an `editor-edit` wasn't applied. A newer reason reads as `error`.
public enum EditorRefusal: String, Equatable, Hashable, Sendable {
  /// `base_rev` isn't the text's revision: a change from elsewhere came first.
  case stale
  /// A change's offsets fall outside the text, inside a character, or run backwards.
  case invalid
  /// The state takes no edits.
  case notEditable = "not-editable"
  case error

  public init(wire: String?) {
    self = wire.flatMap(EditorRefusal.init(rawValue:)) ?? .error
  }
}

/// One change: the text in `from..<to` (UTF-16 offsets) replaced with `text`.
public struct EditorChange: Equatable, Hashable, Sendable {
  public var from: Int
  public var to: Int
  public var text: String

  public init(from: Int, to: Int, text: String = "") {
    self.from = from
    self.to = to
    self.text = text
  }

  init?(object: [String: Any]) {
    let f = MicaMessage.Fields(object)
    guard let from = f.int("from"), let to = f.int("to") else { return nil }
    self.init(from: from, to: to, text: f.string("text") ?? "")
  }

  var object: [String: Any] { ["from": from, "to": to, "text": text] }

  /// Applies `changes` in order, each against the text the one before left (as
  /// `editor::apply_changes` does). False, with `text` untouched, when one falls outside
  /// the text, inside a surrogate pair, or runs backwards.
  public static func apply(_ changes: [EditorChange], to text: NSMutableString) -> Bool {
    if changes.count == 1, let change = changes.first {
      // The usual step, a keystroke: checked and applied in place, with no copy.
      guard change.fits(text) else { return false }
      text.replaceCharacters(in: change.range, with: change.text)
      return true
    }
    let copy = NSMutableString(string: text)
    for change in changes {
      guard change.fits(copy) else { return false }
      copy.replaceCharacters(in: change.range, with: change.text)
    }
    text.setString(copy as String)
    return true
  }

  /// The span it replaces.
  public var range: NSRange { NSRange(location: from, length: to - from) }

  /// Whether it falls inside `text`, forwards, between characters.
  func fits(_ text: NSString) -> Bool {
    from >= 0 && from <= to && to <= text.length
      && Self.isBoundary(from, in: text) && Self.isBoundary(to, in: text)
  }

  /// Whether `offset` falls between characters' code units, not inside a surrogate pair.
  static func isBoundary(_ offset: Int, in text: NSString) -> Bool {
    guard offset > 0, offset < text.length else { return true }
    return !UTF16.isTrailSurrogate(text.character(at: offset))
      || !UTF16.isLeadSurrogate(text.character(at: offset - 1))
  }
}

/// A span of whole lines, in UTF-16 offsets: `from..<to`.
public struct EditorSpan: Equatable, Hashable, Sendable {
  public var from: Int
  public var to: Int

  public init(from: Int, to: Int) {
    self.from = from
    self.to = to
  }

  init?(object: [String: Any]?) {
    guard let object else { return nil }
    let f = MicaMessage.Fields(object)
    guard let from = f.int("from"), let to = f.int("to"), from <= to else { return nil }
    self.init(from: from, to: to)
  }

  public var range: NSRange { NSRange(location: from, length: to - from) }
  public var isEmpty: Bool { from == to }
}

/// One difference of a merge: a span of the editor's text ("Yours") and the disk's.
public struct EditorDifference: Equatable, Hashable, Sendable {
  public var yours: EditorSpan
  public var disk: EditorSpan

  public init(yours: EditorSpan, disk: EditorSpan) {
    self.yours = yours
    self.disk = disk
  }
}

/// The file on disk as the process last read or wrote it, with one chunk of a whole
/// text (`editor-content`).
public struct EditorContentChunk: Equatable, Sendable {
  public var rev: Int
  public var path: String
  public var mediaType: String
  /// The whole text's length in UTF-16 code units, to check the reassembly against.
  public var length: Int?
  public var size: Int
  public var sha256: String
  public var modified: String
  public var chunk: Int
  public var chunks: Int
  public var data: String
  public var tag: String?

  public init(
    rev: Int, path: String, mediaType: String = "text/plain", length: Int? = nil, size: Int = 0,
    sha256: String = "", modified: String = "", chunk: Int = 0, chunks: Int = 1, data: String,
    tag: String? = nil
  ) {
    self.rev = rev
    self.path = path
    self.mediaType = mediaType
    self.length = length
    self.size = size
    self.sha256 = sha256
    self.modified = modified
    self.chunk = chunk
    self.chunks = chunks
    self.data = data
    self.tag = tag
  }
}

/// One chunk of a merge's disk text, with the differences (`editor-merge`).
public struct EditorMergeChunk: Equatable, Sendable {
  public var yoursRev: Int
  public var sha256: String
  public var modified: String
  public var length: Int?
  public var differences: [EditorDifference]
  public var chunk: Int
  public var chunks: Int
  public var data: String
  public var tag: String?

  public init(
    yoursRev: Int, sha256: String, modified: String = "", length: Int? = nil,
    differences: [EditorDifference], chunk: Int = 0, chunks: Int = 1, data: String,
    tag: String? = nil
  ) {
    self.yoursRev = yoursRev
    self.sha256 = sha256
    self.modified = modified
    self.length = length
    self.differences = differences
    self.chunk = chunk
    self.chunks = chunks
    self.data = data
    self.tag = tag
  }
}

/// A frame down: process (or harness) to front ends (an `event`'s payload).
public enum EditorEvent: Equatable, Sendable {
  /// What the editor can do now: the process's first frame, again on every change of
  /// state, and first in the answer to an `editor-refresh`.
  case state(
    EditorState, detail: ViewerDetail = ViewerDetail(), rev: Int, savedRev: Int,
    tag: String? = nil)
  case content(EditorContentChunk)
  /// One step of edits, for every watcher: `rev` is `baseRev` + 1.
  case changes(rev: Int, baseRev: Int, changes: [EditorChange], origin: EditorOrigin)
  /// The file on disk now holds `rev`'s text.
  case saved(rev: Int, sha256: String, modified: String, tag: String? = nil)
  case merge(EditorMergeChunk)
  /// An `editor-edit` that wasn't applied; `rev` is the text's revision now.
  case editRefused(reason: EditorRefusal, baseRev: Int, rev: Int, tag: String? = nil)
  /// The harness's own: whether this watcher writes.
  case role(EditorRole)
  /// The selection, set by the writer or the conversation (fx-microprotocol 1.94.0;
  /// `from` = `to`: the cursor). The conversation's is shown: selected, and scrolled to.
  case selection(rev: Int, selection: EditorSpan, origin: EditorOrigin, tag: String? = nil)
  /// The file moved, and the editor with it (fx-microprotocol 1.95.0; the answer to the
  /// harness's `editor-retarget`): `from` and `path` relative to the microspace root, `rev`
  /// the text's, unchanged. The text, revision, selection and undo are kept.
  case retargeted(from: String, path: String, rev: Int, tag: String? = nil)
  /// The harness's own, to the file's conversation only (fx-microprotocol 1.95.0): its
  /// `view-input` refused before it reached the process. A watcher never gets it; the
  /// harness's protocol tells watchers with a `diagnostic` of its own.
  case diagnostic(text: String, tag: String? = nil)
  /// The end of an `editor-refresh`'s answer, to the watcher that asked (fx-microprotocol
  /// 1.95.0): `rev` the text's, as the answer gave it. Nothing to do on the Mac, which
  /// takes the answer frame by frame.
  case refreshed(rev: Int, tag: String? = nil)
  /// A type this build doesn't know, or a known one without its fields: skipped.
  case unknown(type: String)

  /// The frame on `line` (an `event`'s payload, as JSON text); nil when it isn't a JSON
  /// object with a string `type`.
  public init?(line: String) {
    guard let data = line.data(using: .utf8),
      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return nil }
    self.init(object: object)
  }

  public init?(object: [String: Any]) {
    guard let type = object["type"] as? String else { return nil }
    self = Self.decode(type: type, object) ?? .unknown(type: type)
  }

  private static func decode(type: String, _ object: [String: Any]) -> EditorEvent? {
    let f = MicaMessage.Fields(object)
    let tag = f.string("tag").flatMap { $0.isEmpty ? nil : $0 }
    switch type {
    case "editor-state":
      guard let state = f.string("state") else { return nil }
      return .state(
        EditorState(wire: state), detail: ViewerDetail(object: f.object("detail")),
        rev: f.int("rev") ?? 0, savedRev: f.int("saved_rev") ?? 0, tag: tag)
    case "editor-content":
      guard let rev = f.int("rev"), let data = f.string("data") else { return nil }
      return .content(
        EditorContentChunk(
          rev: rev, path: f.string("path") ?? "", mediaType: f.string("media_type") ?? "text/plain",
          length: f.int("length"), size: f.int("size") ?? 0, sha256: f.string("sha256") ?? "",
          modified: f.string("modified") ?? "", chunk: f.int("chunk") ?? 0,
          chunks: f.int("chunks") ?? 1, data: data, tag: tag))
    case "editor-changes":
      guard let rev = f.int("rev"), let base = f.int("base_rev"),
        let list = object["changes"] as? [[String: Any]]
      else { return nil }
      let changes = list.compactMap(EditorChange.init(object:))
      guard changes.count == list.count else { return nil }
      return .changes(
        rev: rev, baseRev: base, changes: changes, origin: EditorOrigin(wire: f.string("origin")))
    case "editor-saved":
      guard let rev = f.int("rev") else { return nil }
      return .saved(
        rev: rev, sha256: f.string("sha256") ?? "", modified: f.string("modified") ?? "", tag: tag)
    case "editor-merge":
      guard let yours = f.int("yours_rev"), let sha = f.string("sha256"),
        let data = f.string("data"), let list = object["differences"] as? [[String: Any]]
      else { return nil }
      let differences = list.compactMap { item -> EditorDifference? in
        guard let yours = EditorSpan(object: item["yours"] as? [String: Any]),
          let disk = EditorSpan(object: item["disk"] as? [String: Any])
        else { return nil }
        return EditorDifference(yours: yours, disk: disk)
      }
      guard differences.count == list.count else { return nil }
      return .merge(
        EditorMergeChunk(
          yoursRev: yours, sha256: sha, modified: f.string("modified") ?? "",
          length: f.int("length"), differences: differences, chunk: f.int("chunk") ?? 0,
          chunks: f.int("chunks") ?? 1, data: data, tag: tag))
    case "editor-edit-refused":
      return .editRefused(
        reason: EditorRefusal(wire: f.string("reason")), baseRev: f.int("base_rev") ?? 0,
        rev: f.int("rev") ?? 0, tag: tag)
    case "editor-role":
      return .role(EditorRole(wire: f.string("role")))
    case "editor-selection":
      guard let rev = f.int("rev"), let selection = EditorSpan(object: f.object("selection"))
      else { return nil }
      return .selection(
        rev: rev, selection: selection, origin: EditorOrigin(wire: f.string("origin")), tag: tag)
    case "editor-retargeted":
      guard let path = f.string("path") else { return nil }
      return .retargeted(from: f.string("from") ?? "", path: path, rev: f.int("rev") ?? 0, tag: tag)
    case "diagnostic":
      return .diagnostic(text: f.string("text") ?? "", tag: tag)
    case "editor-refreshed":
      return .refreshed(rev: f.int("rev") ?? 0, tag: tag)
    default: return nil
    }
  }
}

/// A frame up: front end to harness to process (an `input`'s payload). There is none
/// that closes: only the harness protocol's `stop` closes an editor.
public enum EditorInput: Equatable, Sendable {
  /// The writer's step of edits, against `baseRev`. `origin` is the harness's alone
  /// (`conversation`, fx-microprotocol 1.94.0); a front end's leaves it nil.
  case edit(
    baseRev: Int, changes: [EditorChange], origin: EditorOrigin? = nil, tag: String? = nil)
  /// Save now (⌘S, Save Again, closing); always answered. `ifPresent` (fx-microprotocol
  /// 4.5.0; omitted from the wire when false) saves only if the file is still on disk at the
  /// moment of writing: when it is gone nothing is written and the answer is the `missing`
  /// state. A front end's own saves leave it false (Save Again writes a removed file back).
  case save(tag: String? = nil, ifPresent: Bool = false)
  /// One chunk of the merged text, ending the merge named by its `sha256`.
  case resolve(sha256: String, chunk: Int = 0, chunks: Int = 1, data: String, tag: String? = nil)
  /// Send the state again and, while there is a text, the content (and the merge).
  case refresh(tag: String? = nil)
  /// The harness's own, from a reader: make it the writer.
  case takeOver(tag: String? = nil)
  /// The writer's selection as it moves (the process keeps it for the file's
  /// conversation's reads), or the conversation's (fx-microprotocol 1.94.0).
  case select(rev: Int, selection: EditorSpan, origin: EditorOrigin? = nil, tag: String? = nil)
  /// The harness's own, to the process: the file moved to `path` (fx-microprotocol
  /// 1.95.0). Mirrored for the wire: a front end never sends it (the harness refuses it).
  case retarget(path: String, tag: String? = nil)

  /// The frame `object` holds (a `view-input`'s payload); nil for a type this build
  /// doesn't write, or one without its fields.
  public init?(object: [String: Any]) {
    let f = MicaMessage.Fields(object)
    let tag = f.string("tag").flatMap { $0.isEmpty ? nil : $0 }
    let origin = f.string("origin").map(EditorOrigin.init(wire:))
    switch f.string("type") {
    case "editor-edit":
      guard let base = f.int("base_rev"), let list = object["changes"] as? [[String: Any]]
      else { return nil }
      let changes = list.compactMap(EditorChange.init(object:))
      guard changes.count == list.count else { return nil }
      self = .edit(baseRev: base, changes: changes, origin: origin, tag: tag)
    case "editor-save": self = .save(tag: tag, ifPresent: f.bool("if_present") ?? false)
    case "editor-resolve":
      guard let sha = f.string("sha256"), let data = f.string("data") else { return nil }
      self = .resolve(
        sha256: sha, chunk: f.int("chunk") ?? 0, chunks: f.int("chunks") ?? 1, data: data, tag: tag)
    case "editor-refresh": self = .refresh(tag: tag)
    case "editor-take-over": self = .takeOver(tag: tag)
    case "editor-selection":
      guard let rev = f.int("rev"), let selection = EditorSpan(object: f.object("selection"))
      else { return nil }
      self = .select(rev: rev, selection: selection, origin: origin, tag: tag)
    case "editor-retarget":
      guard let path = f.string("path") else { return nil }
      self = .retarget(path: path, tag: tag)
    default: return nil
    }
  }

  /// The frame as written on the wire, without a newline.
  public var wireLine: String {
    switch self {
    case .edit(let base, let changes, let origin, let tag):
      Self.json(
        ["type": "editor-edit", "base_rev": base, "changes": changes.map(\.object)]
          .merging(origin.map { ["origin": $0.rawValue] } ?? [:]) { a, _ in a }, tag: tag)
    case .save(let tag, let ifPresent):
      Self.json(
        ["type": "editor-save"].merging(ifPresent ? ["if_present": true] : [:]) { a, _ in a },
        tag: tag)
    case .resolve(let sha, let chunk, let chunks, let data, let tag):
      Self.json(
        ["type": "editor-resolve", "sha256": sha, "data": data]
          .merging(chunk == 0 ? [:] : ["chunk": chunk]) { a, _ in a }
          .merging(chunks == 1 ? [:] : ["chunks": chunks]) { a, _ in a }, tag: tag)
    case .refresh(let tag): Self.json(["type": "editor-refresh"], tag: tag)
    case .takeOver(let tag): Self.json(["type": "editor-take-over"], tag: tag)
    case .select(let rev, let selection, let origin, let tag):
      Self.json(
        [
          "type": "editor-selection", "rev": rev,
          "selection": ["from": selection.from, "to": selection.to],
        ].merging(origin.map { ["origin": $0.rawValue] } ?? [:]) { a, _ in a }, tag: tag)
    case .retarget(let path, let tag): Self.json(["type": "editor-retarget", "path": path], tag: tag)
    }
  }

  /// The resolve of the merge named `sha256` with `text`, in chunks.
  public static func resolve(sha256: String, text: String, tag: String? = nil) -> [EditorInput] {
    let chunks = Editor.chunks(text)
    return chunks.enumerated().map { index, data in
      .resolve(sha256: sha256, chunk: index, chunks: chunks.count, data: data, tag: tag)
    }
  }

  static func json(_ object: [String: Any], tag: String? = nil) -> String {
    var object = object
    if let tag, !tag.isEmpty { object["tag"] = tag }
    let data = try! JSONSerialization.data(
      withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    return String(decoding: data, as: UTF8.self)
  }
}

/// A merge, its disk text whole: the side-by-side view's model, and the merged text
/// each choice makes.
public struct EditorMerge: Equatable, Sendable {
  /// Which side a difference keeps.
  public enum Choice: Equatable, Hashable, Sendable {
    case yours
    case disk
  }

  public var yoursRev: Int
  public var sha256: String
  public var modified: String
  /// The disk's text.
  public var disk: String
  public var differences: [EditorDifference]

  public init(
    yoursRev: Int, sha256: String, modified: String = "", disk: String,
    differences: [EditorDifference]
  ) {
    self.yoursRev = yoursRev
    self.sha256 = sha256
    self.modified = modified
    self.disk = disk
    self.differences = differences
  }

  /// The merged text: `yours`, with each difference's span replaced by the disk's
  /// where `choices` (by difference, `yours` when absent) say so. The text between the
  /// differences is the same on both sides; it's taken from yours.
  public func merged(yours: String, choices: [Int: Choice]) -> String {
    let mine = yours as NSString
    let theirs = disk as NSString
    var result = ""
    var at = 0
    for (index, difference) in differences.enumerated() {
      let from = min(max(difference.yours.from, at), mine.length)
      result += mine.substring(with: NSRange(location: at, length: from - at))
      switch choices[index] ?? .yours {
      case .yours:
        result += mine.substring(with: clamp(difference.yours.range, to: mine.length))
      case .disk:
        result += theirs.substring(with: clamp(difference.disk.range, to: theirs.length))
      }
      at = min(max(difference.yours.to, from), mine.length)
    }
    result += mine.substring(from: at)
    return result
  }

  private func clamp(_ range: NSRange, to length: Int) -> NSRange {
    let start = min(max(0, range.location), length)
    return NSRange(location: start, length: min(range.length, length - start))
  }
}

/// Puts an editor's chunks together: the content's and the merge's. Pure state.
public struct EditorAssembly: Sendable {
  private var content: (first: EditorContentChunk, next: Int, data: String)?
  private var merge: (first: EditorMergeChunk, next: Int, data: String)?

  public init() {}

  /// One chunk of the content: the whole text (in the first chunk's fields) once its
  /// last chunk is in. A chunk 0 starts afresh; a gap drops what was gathered.
  public mutating func take(_ chunk: EditorContentChunk) -> EditorContentChunk? {
    if chunk.chunk == 0 { content = (chunk, 0, "") }
    guard var gathering = content, gathering.next == chunk.chunk, gathering.first.rev == chunk.rev
    else {
      content = nil
      return nil
    }
    gathering.data += chunk.data
    gathering.next += 1
    guard gathering.next >= max(1, gathering.first.chunks) else {
      content = gathering
      return nil
    }
    content = nil
    var whole = gathering.first
    whole.data = gathering.data
    whole.chunk = 0
    whole.chunks = 1
    return whole
  }

  /// One chunk of a merge: the merge, its disk text whole, once its last chunk is in.
  public mutating func take(_ chunk: EditorMergeChunk) -> EditorMerge? {
    if chunk.chunk == 0 { merge = (chunk, 0, "") }
    guard var gathering = merge, gathering.next == chunk.chunk,
      gathering.first.sha256 == chunk.sha256
    else {
      merge = nil
      return nil
    }
    gathering.data += chunk.data
    gathering.next += 1
    guard gathering.next >= max(1, gathering.first.chunks) else {
      merge = gathering
      return nil
    }
    merge = nil
    return EditorMerge(
      yoursRev: chunk.yoursRev, sha256: chunk.sha256, modified: chunk.modified,
      disk: gathering.data, differences: gathering.first.differences)
  }
}
