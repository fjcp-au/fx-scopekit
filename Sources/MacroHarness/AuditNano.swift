import Foundation

// The nanoagents in the audit trail (fx-microprotocol 6.1.0's `nano` entries,
// `docs/audit-log.md`; design `docs/audit-trail-nanoagents-design.md` in fx-agents-arch, "How
// it shows"): the entry's own fields, and the folding of one answer's entries into the one row
// both apps draw. Pure: no view, no clock.
//
// A nanoagent runs on the phone against a provider, with no harness behind it, so its entries
// are the phone's word, written by maha on the phone's report. They carry a conversation id
// (`nano`) and an answer number (`answer`) instead of an agent and a conversation, and the
// phone's own count (`client_seq`) and time (`client_at`). A prompt or an answer is a size,
// never its text; a title is there only when the user named the conversation.

/// The `event` of a `nano` entry.
public enum AuditNanoEvent {
  public static let prompt = "prompt"
  public static let answer = "answer"
  public static let toolCall = "tool-call"
  public static let asked = "asked"
  public static let ended = "ended"
  public static let shown = "shown"
  /// Written by the harness, never sent by the phone: entries the phone's queue lost before this
  /// Mac got them.
  public static let dropped = "dropped"
}

extension AuditEntry {
  /// The nanoagent conversation a `nano` entry is about; nil on a `dropped` entry.
  public var nanoID: String? {
    guard let id = fields["nano"]?.string, !id.isEmpty else { return nil }
    return id
  }

  /// The answer's number in its conversation (a retry has a new one); nil on a `dropped`.
  public var nanoAnswerNumber: Int? { fields["answer"]?.int }

  /// The phone's own count of its entries, from 1; nil on a `dropped` (the harness writes it).
  public var clientSeq: Int? { fields["client_seq"]?.int }

  /// When it happened by the phone's clock, with its offset (`2026-11-24 14:00:03+11:00`), as
  /// sent. The entry's `at` is the moment the harness wrote it.
  public var clientAt: String? { fields["client_at"]?.string }

  /// `clientAt` as a date; nil when it doesn't read.
  public var clientDate: Date? { clientAt.flatMap(HarnessDateTime.date(from:)) }

  /// The phone install's id (`client_id`, a UUID).
  public var clientID: String? { fields["client_id"]?.string }

  /// The conversation's name, only when the user named it (never the first message's line);
  /// nil when it has none.
  public var nanoTitle: String? {
    guard let title = fields["title"]?.string, !title.isEmpty else { return nil }
    return title
  }

  /// A size the entry carries, in bytes: a prompt's or an answer's, a tool call's content.
  public var nanoBytes: Int? { fields["bytes"]?.int }
}

/// A push question a nanoagent asked the user, and what became of it: folded from an `asked` and
/// its `ended` (the one with the same `ask`, in the same answer).
public struct AuditNanoPush: Equatable, Sendable, Identifiable {
  /// The question's id, as the nanoagent made it.
  public var ask: String
  /// The entry that shows the question; nil when it isn't held (paged out, or trimmed).
  public var asked: AuditEntry?
  /// The entry that answers it; nil while it is open, or when it isn't held.
  public var ended: AuditEntry?

  public var id: Int { (asked ?? ended)?.seq ?? 0 }

  public init(ask: String, asked: AuditEntry? = nil, ended: AuditEntry? = nil) {
    self.ask = ask
    self.asked = asked
    self.ended = ended
  }

  /// The repo the push is for, when the question named it.
  public var repo: String? {
    guard let repo = asked?.fields["repo"]?.string, !repo.isEmpty else { return nil }
    return repo
  }

  /// The last commit's message, as the question showed it (the nanoagent's own words).
  public var message: String? {
    guard let text = asked?.fields["message"]?.string, !text.isEmpty else { return nil }
    return text
  }

  /// `allowed`, `cancelled`, `stopped`, `dismissed` or `replaced`; nil while it is open.
  public var outcome: String? { ended?.outcome }

  /// How long the question waited, once answered.
  public var waited: TimeInterval? { ended?.fields["waited_ms"]?.int.map { Double($0) / 1000 } }

  /// "Push of fx-notes?", or "Push?" when the question doesn't say where.
  public var headline: String { repo.map { "Push of \($0)?" } ?? "Push?" }

  /// What became of it, in the words the trail shows. A Stop, a swipe-away and a newer question
  /// all count as Cancel to the nanoagent, and read as what they were.
  public var outcomeText: String {
    switch outcome {
    case "allowed"?: "Allowed on phone"
    case "cancelled"?: "Cancelled"
    case "stopped"?: "Stopped"
    case "dismissed"?: "Dismissed"
    case "replaced"?: "Replaced by a newer question"
    case let other?: other
    case nil: asked == nil ? "Answered" : "Waiting"
    }
  }

  /// Whether the user let the push go ahead.
  public var wasAllowed: Bool { outcome == "allowed" }
}

/// One nanoagent answer, with what it did: the row the trail draws for its entries. The prompt,
/// each tool call, the push question, the notification and the answer share a conversation id
/// and an answer number; a retry has a new number, so the cut-off answer it replaces keeps its
/// own row.
public struct AuditNanoAnswer: Equatable, Sendable {
  /// The conversation's id, and the answer's number in it.
  public var nano: String
  public var number: Int
  /// Every entry of the answer that is held, oldest first.
  public var entries: [AuditEntry]
  /// The oldest entry held: the one the row stands on.
  public var anchor: AuditEntry { entries[0] }
  public var prompt: AuditEntry?
  /// The tool calls, oldest first.
  public var toolCalls: [AuditEntry]
  /// The push questions, oldest first.
  public var pushes: [AuditNanoPush]
  /// The notifications that went out for the answer.
  public var shown: [AuditEntry]
  /// The entry where the answer ended; nil while it runs, or when it isn't held.
  public var answer: AuditEntry?

  init(
    nano: String, number: Int, entries: [AuditEntry], prompt: AuditEntry?, toolCalls: [AuditEntry],
    pushes: [AuditNanoPush], shown: [AuditEntry], answer: AuditEntry?
  ) {
    self.nano = nano
    self.number = number
    self.entries = entries
    self.prompt = prompt
    self.toolCalls = toolCalls
    self.pushes = pushes
    self.shown = shown
    self.answer = answer
  }

  /// The conversation's name, when the user named it.
  public var title: String? { entries.lazy.compactMap(\.nanoTitle).first }

  /// The model that answered, from the prompt.
  public var model: String? { prompt?.fields["model"]?.string }
  public var provider: String? { prompt?.fields["provider"]?.string }
  /// `chat`, `repo` or `car`.
  public var mode: String? { prompt?.fields["mode"]?.string }
  /// The repo attached, when there was one.
  public var repo: String? { prompt?.fields["repo"]?.string }
  /// The prompt's size, in bytes; its text is never stored.
  public var promptBytes: Int? { prompt?.nanoBytes }
  /// The answer's size, in bytes.
  public var answerBytes: Int? { answer?.nanoBytes }
  public var inputTokens: Int? { answer?.fields["input_tokens"]?.int }
  public var outputTokens: Int? { answer?.fields["output_tokens"]?.int }
  /// Whether this try replaced a cut-off one (`retry` on its prompt).
  public var isRetry: Bool { prompt?.fields["retry"]?.bool == true }

  /// What names the conversation: its title when the user named it, else the model, else "a
  /// nanoagent". Never a prompt's words: the fallback title is not stored.
  public var label: String { title ?? model ?? "a nanoagent" }

  /// "Nanoagent · Trip planning answered", or "Nanoagent · gpt-5.1 answered" for an
  /// unnamed conversation. An answer not held reads "was asked" (its prompt is) or just names
  /// the nanoagent (only its push question or its tools are).
  public var headline: String {
    if answer != nil { return "Nanoagent · \(label) answered" }
    if prompt != nil { return "Nanoagent · \(label) was asked" }
    return "Nanoagent · \(label)"
  }

  /// `done`, `cut-off`, `stopped` or `failed`; nil until an answer is held.
  public var outcome: String? { answer?.outcome }

  /// The row's status: nil for an answer that is done, else in words, as an agent's turn says
  /// how it ended ("Cut off", "Stopped", "Failed: the provider timed out"). An answer not held
  /// says "No answer recorded" once its prompt is, as a nanoagent that was killed leaves none.
  public var status: String? {
    switch outcome {
    case "done"?: nil
    case "cut-off"?: "Cut off"
    case "stopped"?: "Stopped"
    case "failed"?:
      (answer?.fields["why"]?.string).flatMap { $0.isEmpty ? nil : "Failed: \($0)" } ?? "Failed"
    case let other?: other
    case nil: prompt != nil ? "No answer recorded" : nil
    }
  }

  /// Whether the status is a problem: a failure.
  public var isProblem: Bool { outcome == "failed" }

  /// How long the answer took ("12 s", "3 min 5 s").
  public var duration: String? {
    answer?.fields["ms"]?.int.map { AuditNotificationOutcome.duration(Double($0) / 1000) }
  }

  /// What the nanoagent did, in a few words: "3 files changed, 1 commit, pushed". A tool call
  /// that failed counts for nothing; a file counts once however often it was written. Nil when
  /// it changed nothing.
  public var summary: String? {
    let changes: Set<String> = ["write_file", "edit_file", "delete_file"]
    let worked = toolCalls.filter { $0.fields["ok"]?.bool != false }
    let files = Set(
      worked.filter { changes.contains($0.tool ?? "") }.map { $0.fields["path"]?.string ?? "" })
    let commits = worked.filter { $0.tool == "git_commit" }.count
    let pushed = worked.contains { $0.tool == "git_push" }
    var parts: [String] = []
    if !files.isEmpty { parts.append("\(files.count) file\(files.count == 1 ? "" : "s") changed") }
    if commits > 0 { parts.append("\(commits) commit\(commits == 1 ? "" : "s")") }
    if pushed { parts.append("pushed") }
    return parts.isEmpty ? nil : parts.joined(separator: ", ")
  }

  /// A notification went out for the answer ("Notified").
  public var wasNotified: Bool { !shown.isEmpty }

  /// When it happened, by the phone's clock (the anchor's `client_at`); the harness's own
  /// `at` when that doesn't read.
  public var date: Date? { anchor.clientDate ?? anchor.date }

  /// "reported at ‹at›" when the harness wrote the entry more than a minute after the phone
  /// says it happened (the phone was offline, and sent it later); nil otherwise.
  public var reportedNote: String? {
    guard let sent = anchor.clientDate, let written = anchor.date,
      written.timeIntervalSince(sent) > 60
    else { return nil }
    return "reported at \(anchor.at)"
  }
}

/// A `dropped` entry: the harness's note that the phone's queue lost entries before this Mac
/// got them.
public struct AuditNanoDropped: Equatable, Sendable {
  public var entry: AuditEntry

  /// How many entries were lost (the gap in the phone's count).
  public var count: Int { max(entry.fields["count"]?.int ?? 0, 0) }
  /// The phone's time on the first entry received after the gap.
  public var oldestClientAt: String? { entry.fields["oldest_client_at"]?.string }

  /// "3 nanoagent entries lost before this Mac got them".
  public var headline: String {
    count == 1
      ? "1 nanoagent entry lost before this Mac got it"
      : "\(count) nanoagent entries lost before this Mac got them"
  }
}

/// The folding of the `nano` entries, for `AuditTrailRows`.
enum AuditNanoFolding {
  struct Result {
    /// The answers, by the seq of the entry each row stands on.
    var answers: [Int: AuditNanoAnswer] = [:]
    /// The `dropped` entries, by seq.
    var dropped: [Int: AuditNanoDropped] = [:]
    /// The entries folded into an answer's row, other than its anchor.
    var hidden = Set<Int>()
  }

  private static let events: Set<String> = [
    AuditNanoEvent.prompt, AuditNanoEvent.answer, AuditNanoEvent.toolCall,
    AuditNanoEvent.asked, AuditNanoEvent.ended, AuditNanoEvent.shown,
  ]

  /// Folds the `nano` entries (oldest first): an answer's entries share the conversation id and
  /// the answer's number. An entry of an event this build doesn't know, or one with no
  /// conversation id or no answer number, is a plain row of its own.
  static func fold(_ oldestFirst: [AuditEntry]) -> Result {
    var result = Result()
    var groups: [String: [AuditEntry]] = [:]
    var order: [String] = []
    for entry in oldestFirst where entry.kind == AuditKind.nano {
      if entry.event == AuditNanoEvent.dropped {
        result.dropped[entry.seq] = AuditNanoDropped(entry: entry)
        continue
      }
      guard let event = entry.event, events.contains(event), let nano = entry.nanoID,
        let number = entry.nanoAnswerNumber
      else { continue }
      let key = "\(nano)\u{1}\(number)"
      if groups[key] == nil { order.append(key) }
      groups[key, default: []].append(entry)
    }
    for key in order {
      guard let entries = groups[key], let first = entries.first, let nano = first.nanoID,
        let number = first.nanoAnswerNumber
      else { continue }
      var prompt: AuditEntry?
      var answer: AuditEntry?
      var calls: [AuditEntry] = []
      var shown: [AuditEntry] = []
      var pushes: [AuditNanoPush] = []
      var pushAt: [String: Int] = [:]  // an ask id -> its place in `pushes`
      for entry in entries {
        switch entry.event {
        case AuditNanoEvent.prompt?: if prompt == nil { prompt = entry }
        case AuditNanoEvent.answer?: answer = entry
        case AuditNanoEvent.toolCall?: calls.append(entry)
        case AuditNanoEvent.shown?: shown.append(entry)
        case AuditNanoEvent.asked?:
          let ask = entry.ask ?? ""
          pushAt[ask] = pushes.count
          pushes.append(AuditNanoPush(ask: ask, asked: entry))
        case AuditNanoEvent.ended?:
          let ask = entry.ask ?? ""
          if let place = pushAt[ask], pushes[place].ended == nil {
            pushes[place].ended = entry
          } else {
            pushAt[ask] = pushes.count
            pushes.append(AuditNanoPush(ask: ask, ended: entry))
          }
        default: break
        }
      }
      result.answers[first.seq] = AuditNanoAnswer(
        nano: nano, number: number, entries: entries, prompt: prompt, toolCalls: calls,
        pushes: pushes, shown: shown, answer: answer)
      for entry in entries.dropFirst() { result.hidden.insert(entry.seq) }
    }
    return result
  }
}
