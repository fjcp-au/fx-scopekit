import Foundation

/// The viewer protocol (fx-microprotocol 1.74.0, its `docs/viewer-protocol.md` and
/// `crates/microprotocol/src/viewer.rs`): the frames of the macro harness's `viewer`
/// session kind. A viewer session is a read-only view of one file, for the human: a
/// sandboxed process reads the file and sends it down, again on every change; a front
/// end draws what it is sent and asks for the files the document links to. The frames
/// ride in the harness protocol's `event` and `input` payloads, untouched.
///
/// Additive, as every wire here: a frame type this build doesn't know decodes as
/// `unknown`, and a field it doesn't know is ignored.
public enum Viewer {
  /// The session kind, as the harness's `hello.kinds` and `start` name it.
  public static let kind = "viewer"
  /// How much of the file one chunk holds at most.
  public static let chunkBytes = 1024 * 1024
  /// The cap: a larger file (or linked resource) isn't sent.
  public static let sizeCapBytes = 50 * 1024 * 1024

  public static let pdf = "application/pdf"
  public static let png = "image/png"
  public static let jpeg = "image/jpeg"
  public static let gif = "image/gif"
  public static let heic = "image/heic"
  public static let tiff = "image/tiff"
  public static let webp = "image/webp"
  public static let svg = "image/svg+xml"
  public static let html = "text/html"
  public static let markdown = "text/markdown"
  /// A file whose type the process can't tell.
  public static let unknownType = "application/octet-stream"

  /// How many chunks a file of `size` bytes comes in: one or more (an empty file is one
  /// chunk with no data).
  public static func chunkCount(size: Int) -> Int {
    max(1, (max(0, size) + chunkBytes - 1) / chunkBytes)
  }

  /// A viewer session's start payload (`{path}`, as JSON text): the file, relative to
  /// the start's location, `/`-separated.
  public static func startPayload(path: String) -> String {
    ViewerInput.json(["path": path])
  }
}

/// Which viewer draws a media type. The set of types is open: one with no viewer of its
/// own goes to the catch-all.
public enum ViewerFormat: String, Equatable, Hashable, Sendable, CaseIterable {
  case pdf
  case image
  case svg
  case html
  case markdown
  /// The catch-all (Quick Look).
  case other

  public init(mediaType: String) {
    // A type may carry parameters (`text/html; charset=utf-8`).
    let bare =
      mediaType.split(separator: ";").first.map {
        $0.trimmingCharacters(in: .whitespaces).lowercased()
      } ?? ""
    switch bare {
    case Viewer.pdf: self = .pdf
    case Viewer.png, Viewer.jpeg, Viewer.gif, Viewer.heic, Viewer.tiff, Viewer.webp: self = .image
    case Viewer.svg: self = .svg
    case Viewer.html: self = .html
    case Viewer.markdown: self = .markdown
    default: self = .other
    }
  }

  /// The viewer a file's name suggests, before any content has said its media type (a
  /// row's icon for a viewer that hasn't loaded, or whose file is missing).
  public init(fileName: String) {
    let ext = (fileName as NSString).pathExtension.lowercased()
    switch ext {
    case "pdf": self = .pdf
    case "png", "jpg", "jpeg", "gif", "heic", "heif", "tif", "tiff", "webp": self = .image
    case "svg": self = .svg
    case "html", "htm": self = .html
    case "md", "markdown": self = .markdown
    default: self = .other
    }
  }
}

/// Whether the file can be shown (`viewer-state`'s `state`, and a failed resource's
/// `reason`). A state newer than this build reads as `error`.
public enum ViewerState: String, Equatable, Hashable, Sendable {
  /// The file is being shown: its content follows.
  case ok
  /// No such file (deleted, or never there); `ok` follows if it comes back.
  case missing
  /// The `[toolbox]` rules refuse it.
  case refused
  /// It is over the cap.
  case tooLarge = "too-large"
  /// Anything else that stops it being read.
  case error

  public init(wire: String?) {
    self = wire.flatMap(ViewerState.init(rawValue:)) ?? .error
  }
}

/// What goes with a state: each field only when known.
public struct ViewerDetail: Equatable, Hashable, Sendable {
  /// A sentence for the human, safe to show as it is.
  public var message: String?
  /// For `refused`: the rule that refused it, as the sandbox words it.
  public var rule: String?
  /// For `too-large`: the file's size and the cap, in bytes.
  public var size: Int?
  public var cap: Int?

  public init(message: String? = nil, rule: String? = nil, size: Int? = nil, cap: Int? = nil) {
    self.message = message
    self.rule = rule
    self.size = size
    self.cap = cap
  }

  init(object: [String: Any]?) {
    let f = MicaMessage.Fields(object ?? [:])
    self.init(
      message: f.string("message"), rule: f.string("rule"), size: f.int("size"), cap: f.int("cap"))
  }
}

/// One chunk of the file (`viewer-content`). Every chunk of a `seq` carries the same
/// fields but `chunk` and `data`, and they come in order.
public struct ViewerContentChunk: Equatable, Sendable {
  /// Which reading of the file this is: 1 for the first, one more for each change sent.
  public var seq: Int
  /// The file, relative to the microspace root.
  public var path: String
  public var mediaType: String
  /// The whole file's size in bytes, and its SHA-256 as lower-case hex.
  public var size: Int
  public var sha256: String
  /// When it was last modified: RFC 3339 with its offset.
  public var modified: String
  /// This chunk's index, from 0, and how many there are.
  public var chunk: Int
  public var chunks: Int
  public var data: Data
  /// The `viewer-refresh`'s tag, when this answers one.
  public var tag: String?

  public init(
    seq: Int, path: String, mediaType: String, size: Int, sha256: String = "",
    modified: String = "", chunk: Int = 0, chunks: Int = 1, data: Data, tag: String? = nil
  ) {
    self.seq = seq
    self.path = path
    self.mediaType = mediaType
    self.size = size
    self.sha256 = sha256
    self.modified = modified
    self.chunk = chunk
    self.chunks = chunks
    self.data = data
    self.tag = tag
  }
}

/// One chunk of a linked file (`viewer-resource`): the answer to a request. A small
/// resource is one frame.
public struct ViewerResourceChunk: Equatable, Sendable {
  /// The request's id and path, as they were sent.
  public var id: String
  public var path: String
  public var mediaType: String
  public var chunk: Int
  public var chunks: Int
  public var data: Data
  public var tag: String?

  public init(
    id: String, path: String, mediaType: String, chunk: Int = 0, chunks: Int = 1, data: Data,
    tag: String? = nil
  ) {
    self.id = id
    self.path = path
    self.mediaType = mediaType
    self.chunk = chunk
    self.chunks = chunks
    self.data = data
    self.tag = tag
  }
}

/// A frame down: process to harness to front ends (an `event`'s payload).
public enum ViewerEvent: Equatable, Sendable {
  /// Whether the file can be shown: the process's first frame, again on every change of
  /// state, and first in the answer to a `viewer-refresh` (which `tag` then echoes).
  case state(ViewerState, detail: ViewerDetail = ViewerDetail(), tag: String? = nil)
  case content(ViewerContentChunk)
  case resource(ViewerResourceChunk)
  /// Why a linked file can't be had: `reason` is a state, never `ok`.
  case resourceFailed(
    id: String, reason: ViewerState, detail: ViewerDetail = ViewerDetail(), tag: String? = nil)
  /// The answer to a `viewer-link-request`: which file `target` (as written) names.
  case link(id: String, target: String, answer: WikiAnswer, tag: String? = nil)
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

  /// The frame an already-decoded JSON object holds; nil without a string `type`.
  public init?(object: [String: Any]) {
    guard let type = object["type"] as? String else { return nil }
    self = Self.decode(type: type, object) ?? .unknown(type: type)
  }

  private static func decode(type: String, _ object: [String: Any]) -> ViewerEvent? {
    let f = MicaMessage.Fields(object)
    let tag = f.string("tag").flatMap { $0.isEmpty ? nil : $0 }
    let detail = ViewerDetail(object: f.object("detail"))
    switch type {
    case "viewer-state":
      guard let state = f.string("state") else { return nil }
      return .state(ViewerState(wire: state), detail: detail, tag: tag)
    case "viewer-content":
      guard let seq = f.int("seq"), let path = f.string("path"),
        let data = f.string("data").flatMap({ Data(base64Encoded: $0) })
      else { return nil }
      return .content(
        ViewerContentChunk(
          seq: seq, path: path, mediaType: f.string("media_type") ?? Viewer.unknownType,
          size: f.int("size") ?? data.count, sha256: f.string("sha256") ?? "",
          modified: f.string("modified") ?? "", chunk: f.int("chunk") ?? 0,
          chunks: f.int("chunks") ?? 1, data: data, tag: tag))
    case "viewer-resource":
      guard let id = f.string("id"),
        let data = f.string("data").flatMap({ Data(base64Encoded: $0) })
      else { return nil }
      return .resource(
        ViewerResourceChunk(
          id: id, path: f.string("path") ?? "",
          mediaType: f.string("media_type") ?? Viewer.unknownType, chunk: f.int("chunk") ?? 0,
          chunks: f.int("chunks") ?? 1, data: data, tag: tag))
    case "viewer-resource-failed":
      guard let id = f.string("id") else { return nil }
      // Never `ok`: a failure that claims it is one this build can't read.
      let reason = ViewerState(wire: f.string("reason"))
      return .resourceFailed(
        id: id, reason: reason == .ok ? .error : reason, detail: detail, tag: tag)
    case "viewer-link":
      guard let id = f.string("id") else { return nil }
      let target = f.string("target") ?? ""
      let answer: WikiAnswer
      if let path = f.string("path"), !path.isEmpty {
        answer = .file(path)
      } else if let matches = (object["matches"] as? [Any])?.compactMap({ $0 as? String }),
        !matches.isEmpty
      {
        answer = .ambiguous(matches)
      } else {
        answer = .missing
      }
      return .link(id: id, target: target, answer: answer, tag: tag)
    default: return nil
    }
  }
}

/// What the viewer process says a `[[wiki link]]` names (its target as written, resolved
/// by unique path ending in the document's work tree).
public enum WikiAnswer: Equatable, Sendable {
  /// The one match: a path relative to the microspace root.
  case file(String)
  /// Two or more matches, sorted.
  case ambiguous([String])
  /// No file ends so.
  case missing
  /// No answer came: an older harness or viewer, or none in time. The front end falls back
  /// to the target beside the document (`WikiLink.fallbackPath`).
  case unanswered

  /// The sentence a front end shows for a link that names no one file; nil for a file
  /// and for no answer.
  public func problem(target: String) -> String? {
    switch self {
    case .missing:
      return "No file in this microspace ends with “\(target)”."
    case .ambiguous(let matches):
      return
        "\(matches.count) files end with “\(target)”: \(matches.joined(separator: ", ")). Write more of the path, or start it with $/."
    case .file, .unanswered:
      return nil
    }
  }
}

/// A frame up: front end to harness to process (an `input`'s payload). There is none
/// that writes, and none that closes: only the harness protocol's `stop` closes a viewer.
public enum ViewerInput: Equatable, Sendable {
  /// A file the document links to: `id` is the front end's own, unique among its open
  /// requests; `path` is relative to the document's folder, `/`-separated, as the
  /// document wrote it, percent-decoded (`..` parts allowed; the process refuses what
  /// leaves the microspace or its rules).
  case resourceRequest(id: String, path: String, tag: String? = nil)
  /// Send the state again and, when it is `ok`, the content: for a front end that
  /// joined late or lost it (the harness keeps no copy).
  case refresh(tag: String? = nil)
  /// Which file a `[[wiki link]]` names: `id` is the front end's own, `target` the file
  /// part as written (percent-decoded, without `|label` or `#heading`).
  case linkRequest(id: String, target: String, tag: String? = nil)

  /// The frame as written on the wire, without a newline.
  public var wireLine: String {
    switch self {
    case .resourceRequest(let id, let path, let tag):
      Self.json(["type": "viewer-resource-request", "id": id, "path": path], tag: tag)
    case .refresh(let tag):
      Self.json(["type": "viewer-refresh"], tag: tag)
    case .linkRequest(let id, let target, let tag):
      Self.json(["type": "viewer-link-request", "id": id, "target": target], tag: tag)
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

/// One whole reading of the file, its chunks put together.
public struct ViewerFile: Equatable, Sendable {
  public var seq: Int
  /// The file, relative to the microspace root.
  public var path: String
  public var mediaType: String
  public var sha256: String
  public var modified: String
  public var data: Data

  public init(
    seq: Int, path: String, mediaType: String, sha256: String = "", modified: String = "",
    data: Data
  ) {
    self.seq = seq
    self.path = path
    self.mediaType = mediaType
    self.sha256 = sha256
    self.modified = modified
    self.data = data
  }

  public var format: ViewerFormat { ViewerFormat(mediaType: mediaType) }
  /// The file's name: its path's last part.
  public var name: String { (path as NSString).lastPathComponent }
}

/// One linked file, whole.
public struct ViewerResource: Equatable, Sendable {
  public var path: String
  public var mediaType: String
  public var data: Data

  public init(path: String, mediaType: String, data: Data) {
    self.path = path
    self.mediaType = mediaType
    self.data = data
  }
}

/// Puts a viewer's chunks together: the document's (`take(_: ViewerContentChunk)`) and
/// each linked file's, by request id. Pure state, so it is tested without a session.
public struct ViewerAssembly: Sendable {
  private var content: (seq: Int, chunks: Int, next: Int, data: Data)?
  private var resources: [String: (chunks: Int, next: Int, data: Data)] = [:]

  public init() {}

  /// One chunk of the document: the whole file once its last chunk is in. A chunk of a
  /// newer `seq` before the last one finished means the file changed mid-send: the
  /// unfinished one is dropped. A chunk of an older `seq` than the one being gathered
  /// is skipped. A gap drops what was gathered; that reading never completes.
  public mutating func take(_ chunk: ViewerContentChunk) -> ViewerFile? {
    if let gathering = content, chunk.seq < gathering.seq { return nil }
    if chunk.chunk == 0 {
      content = (chunk.seq, max(1, chunk.chunks), 0, Data())
    }
    guard var gathering = content, gathering.seq == chunk.seq, gathering.next == chunk.chunk
    else {
      content = nil
      return nil
    }
    gathering.data.append(chunk.data)
    gathering.next += 1
    guard gathering.next >= gathering.chunks else {
      content = gathering
      return nil
    }
    content = nil
    return ViewerFile(
      seq: chunk.seq, path: chunk.path, mediaType: chunk.mediaType, sha256: chunk.sha256,
      modified: chunk.modified, data: gathering.data)
  }

  /// One chunk of a linked file: the whole file once its last chunk is in.
  public mutating func take(_ chunk: ViewerResourceChunk) -> ViewerResource? {
    if chunk.chunk == 0 {
      resources[chunk.id] = (max(1, chunk.chunks), 0, Data())
    }
    guard var gathering = resources[chunk.id], gathering.next == chunk.chunk else {
      resources[chunk.id] = nil
      return nil
    }
    gathering.data.append(chunk.data)
    gathering.next += 1
    guard gathering.next >= gathering.chunks else {
      resources[chunk.id] = gathering
      return nil
    }
    resources[chunk.id] = nil
    return ViewerResource(path: chunk.path, mediaType: chunk.mediaType, data: gathering.data)
  }

  /// A request that failed, or was given up on: what was gathered for it goes.
  public mutating func drop(resource id: String) {
    resources[id] = nil
  }

  /// Everything gathered so far goes (a new reading of the document: its resources are
  /// asked for afresh).
  public mutating func dropResources() {
    resources = [:]
  }
}
