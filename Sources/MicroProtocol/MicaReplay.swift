import Foundation
import MacsSharedCore

/// Protocol version 2's replay of the conversation record, drawn in the live session's
/// own rows: what a turn would have shown had it happened in this pane. MICA has
/// already chosen the segment, the entries and the cuts (a cut field carries its
/// `[... N bytes left out ...]` marker); this side only maps entries to rows. The same
/// grammar as fx-microscope's replay (its `replay.rs`), in MACS's row kinds.
public enum MicaReplay {
  /// Adds the rows `entry` draws to `rows`. A tool result is noted on the tool row
  /// before it, as live (`MicaTranscript` on `tool-result`; see `resultNote`);
  /// `session`, `retract` and unknown kinds draw nothing — a retracted entry stays in
  /// the record, and so on screen, as it was. A compaction draws as its one quiet row
  /// (see the other `draw`), its summary not kept; a network report with a call, on
  /// nothing (its call's row carries it), unless `finish` is called.
  public static func draw(_ entry: MicaRecordEntry, into rows: inout [MicaTranscript.Content]) {
    var extras = Extras()
    draw(entry, into: &rows, extras: &extras)
  }

  /// What a replay keeps beside its rows, by their indices in `rows`.
  public struct Extras: Sendable {
    /// Each compaction row's `CompactionSummary`.
    public var compactions: [Int: CompactionSummary] = [:]
    /// Each tool row's network reports.
    public var network: [Int: CallNetwork] = [:]
    /// Every replayed call's tool row, by call id.
    public var callRows: [String: Int] = [:]
    /// Reports whose call's row hasn't come yet (with the claude core, a call's reports
    /// are recorded before its `tool_call`), with the notice each would draw.
    public var pendingNet: [PendingReport] = []
    /// Each row's time: the `at` of the entry that drew it (RFC 3339, as the record has it),
    /// by the row's index. A row a later entry changed keeps its first entry's.
    public var rowAt: [Int: String] = [:]
    /// Each row's record `seq`: the entry that drew it. A row with no entry of its own (a
    /// turn's usage line, a net notice at the end) has the `seq` of the row before it, so a
    /// front trim at a record boundary never parts it from its record.
    public var rowSeq: [Int: Int] = [:]
    /// Where each call's row ran, by the row's index: the `sandboxed` of its `tool_call` entry.
    /// A row whose entry says nothing is absent.
    public var rowSandboxed: [Int: Bool] = [:]
    /// How each call ended, by its tool row's index: its `tool_result` entry's `content`
    /// (cut as the record cut it) and `ok`. A call with no result is absent.
    public var rowResult: [Int: CallResult] = [:]
    /// The usage of the turn in progress, summed from its `assistant` entries' `usage`; nil
    /// until one carries it. It becomes a `.turnUsage` row where the turn ends (the next
    /// `user` entry, or `finish`), as the live turn's does at its prompt.
    public var turn: TurnUsage?
    /// The `at` of the turn's latest entry: when its usage line says it ended.
    public var turnLastAt: String?

    public init() {}
  }

  /// A network report waiting for its call's row, and the notice it was.
  public struct PendingReport: Sendable {
    public var call: String
    public var notice: MicaTranscript.Content
    public var report: NetReport
    /// The `at` of the entry that recorded it, when it came from a replay.
    public var at: String?
  }

  /// `draw`, keeping what the rows can't hold in `extras`.
  ///
  /// A compaction is one `.notice` row of `CompactionSummary.text` (harness voice),
  /// whose summary is in `extras.compactions`; MICA's `[compacted: …]` notice folds
  /// into the latest compaction row without one, its figures filling any the entry
  /// lacked, or, when there's none (the entry was before the cap, or a turn ended
  /// without it), is a compaction row of its own, with no summary.
  ///
  /// A recorded network report with a `call` draws no row: it joins that call's tool
  /// row in `extras.network`, by the call, never by position, or waits for the row in
  /// `extras.pendingNet`. A routine `[rate limit: …]` notice draws nothing: the usage
  /// gauge shows it.
  ///
  /// What each row shows of its time and the turn's usage, as the live session does: every
  /// row noted in `extras.rowAt` with the `at` of the entry that drew it, and, where a turn
  /// ends, a `.turnUsage` row of the sum of its `assistant` entries' `usage` (none when no
  /// entry carried one: an older record, or the claude core). A turn ends where the next
  /// `user` entry begins, or at `finish`; one cut by the replay's cap shows what is left of it.
  /// A replay that ends in a running turn (a front end attaching mid-turn) draws that turn's
  /// line for the part it replayed, and the live turn draws its own at its prompt, for the
  /// `usage` events after the attach: two partial lines, never one counted twice.
  public static func draw(
    _ entry: MicaRecordEntry, into rows: inout [MicaTranscript.Content], extras: inout Extras
  ) {
    if case .user = entry.body { endTurn(&rows, extras: &extras) }
    let before = rows.count
    drawBody(entry, into: &rows, extras: &extras)
    for index in before..<rows.count {
      extras.rowAt[index] = entry.at
      extras.rowSeq[index] = entry.seq
      if case .toolCall = entry.body, let sandboxed = entry.sandboxed {
        extras.rowSandboxed[index] = sandboxed
      }
    }
    if case .assistant = entry.body, let usage = entry.usage {
      extras.turn = (extras.turn ?? TurnUsage()).adding(usage)
    }
    if extras.turn != nil { extras.turnLastAt = entry.at }
  }

  /// The turn in progress, if it has usage, as its `.turnUsage` row: ended when its last entry
  /// was filed, as the live turn's is when its prompt came.
  private static func endTurn(_ rows: inout [MicaTranscript.Content], extras: inout Extras) {
    guard var turn = extras.turn else { return }
    turn.endedAt = extras.turnLastAt.flatMap(TurnUsage.date(fromRecordTime:))
    extras.rowAt[rows.count] = extras.turnLastAt
    extras.rowSeq[rows.count] = extras.rowSeq[rows.count - 1]
    rows.append(.turnUsage(turn))
    extras.turn = nil
    extras.turnLastAt = nil
  }

  private static func drawBody(
    _ entry: MicaRecordEntry, into rows: inout [MicaTranscript.Content], extras: inout Extras
  ) {
    if case .notice(let text, let voice) = entry.body, let report = entry.net, let call = report.call {
      if let row = extras.callRows[call] {
        extras.network[row, default: CallNetwork()].add(report)
      } else {
        extras.pendingNet.append(
          PendingReport(call: call, notice: .notice(text, voice), report: report, at: entry.at))
      }
      return
    }
    switch entry.body {
    case .user(let text):
      let shown = TurnContext.shown(message: text, context: entry.context)
      // an entry may have no words of its own (a harness one, with only its notes): never an
      // empty row, as the live draw
      if !shown.text.isEmpty {
        rows.append(
          entry.origin.map { .harnessLine(shown.text, origin: $0) } ?? .submission(shown.text))
      }
      if let chip = shown.chip { rows.append(.editorContext(chip)) }
      for note in shown.notes { rows.append(MicaTranscript.noteRow(note)) }
    case .assistant(let text, _):
      if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { rows.append(.answer(text)) }
    case .toolCall(let callID, let tool, let arguments):
      rows.append(
        .tool(
          name: bannerName(tool), args: bannerArgs(arguments),
          attention: Self.ranUnsandboxed(tool: tool, arguments: arguments) ? .stop : .plain,
          log: [],
          arguments: arguments))
      if !callID.isEmpty {
        let row = rows.count - 1
        extras.callRows[callID] = row
        for waiting in extras.pendingNet where waiting.call == callID {
          extras.network[row, default: CallNetwork()].add(waiting.report)
        }
        extras.pendingNet.removeAll { $0.call == callID }
      }
    case .toolResult(let callID, let tool, let ok, let content, _, let show):
      // A result names its call: one whose call is before the window has no row. Only an
      // older MICA's, with no call id, goes to the last row.
      var arguments: [String: MicaJSONValue]?
      if let row = callID.isEmpty ? rows.indices.last : extras.callRows[callID],
        case .tool(_, _, _, _, let callArguments) = rows[row]
      {
        arguments = callArguments
        extras.rowResult[row] = CallResult(
          ok: ok, output: content, outputBytes: entry.truncated ? entry.originalLengths["/content"] : nil)
      }
      if let note = resultNote(tool: tool, ok: ok, text: content),
        let last = rows.indices.last,
        case .tool(let name, let args, let attention, let log, let arguments) = rows[last]
      {
        rows[last] = .tool(
          name: name, args: args, attention: attention, log: log + [note], arguments: arguments)
      }
      // The card comes after the call's row and its note, whole: the harness capped it.
      if let show { rows.append(.shown(label: ShownText.label(arguments: arguments), show)) }
    case .approval(_, _, let answer, let approved):
      rows.append(.decision(MicaTranscript.decisionLabel(answer: answer, approved: approved)))
    case .shell(let command, let output, let code, let shared):
      rows.append(.shell(command: command, shared: shared, output: output, code: code))
    case .notice(let text, _) where RateLimitNotice.isRoutine(text): break
    case .notice(let text, _) where CompactionSummary.isNotice(text):
      let compactions = extras.compactions
      if let index = compactions.keys.filter({ !compactions[$0]!.noticeFolded }).max(),
        let row = compactions[index]
      {
        let folded = row.folding(notice: text)
        extras.compactions[index] = folded
        rows[index] = .notice(folded.text, .harness)
      } else if let row = CompactionSummary(notice: text) {
        extras.compactions[rows.count] = row
        rows.append(.notice(row.text, .harness))
      }
    case .notice(let text, let voice):
      if let last = rows.indices.last, case .notice(let previous, voice, nil) = rows[last],
        let run = netRun(previous, then: text)
      {
        rows[last] = .notice(run, voice)
      } else {
        rows.append(.notice(text, voice))
      }
    case .compaction(let summary, _, _, let preTokens, let postTokens):
      let row = CompactionSummary(
        preTokens: preTokens, postTokens: postTokens, summary: summaryText(summary))
      extras.compactions[rows.count] = row
      rows.append(.notice(row.text, .harness))
    case .emergency(let state, let provider, let by):
      let name = UntrustedText.display(provider) ?? "the emergency provider"
      let who = UntrustedText.display(by).map { " (by \($0))" } ?? ""
      rows.append(
        .notice(
          state == .on
            ? "Switched to the emergency provider \(name)\(who)"
            : "Switched back from the emergency provider \(name)\(who)", .harness))
    case .emergencyClear(let reason):
      let why = UntrustedText.display(reason).map { ": \($0)" } ?? ""
      rows.append(.notice("Emergency context cleared\(why)", .harness))
    case .session, .retract, .emergencyCompaction, .unknown: break
    }
  }

  /// The end of a replay: reports whose call never got a row (its `tool_call` was
  /// before the cap) draw as the notices they were, at the end, rather than vanish.
  public static func finish(_ rows: inout [MicaTranscript.Content], extras: inout Extras) {
    for waiting in extras.pendingNet {
      if let last = rows.indices.last, case .notice(let previous, let voice, nil) = rows[last],
        case .notice(let text, voice, _) = waiting.notice, let run = netRun(previous, then: text)
      {
        rows[last] = .notice(run, voice)
      } else {
        extras.rowAt[rows.count] = waiting.at
        extras.rowSeq[rows.count] = extras.rowSeq[rows.count - 1]
        rows.append(waiting.notice)
      }
    }
    extras.pendingNet = []
    endTurn(&rows, extras: &extras)
  }

  /// One line for a run of the same `[net: …]` report, as MICA draws it live since
  /// fx-microharness 715a579 (9 Nov): `[net: … × N]`. Older records hold every repeat (a
  /// build's refused fetches, one red paragraph each); newer ones the first line and then
  /// MICA's own count line, which counts the whole run, so it is folded in as it stands.
  /// Nil unless both are `net:` reports of the same thing.
  static func netRun(_ previous: String, then next: String) -> String? {
    guard let (base, count) = netReport(previous), let (nextBase, nextCount) = netReport(next),
      base == nextBase
    else { return nil }
    let shown = count ?? 1
    let total = nextCount.map { max($0, shown) } ?? shown + 1
    return "[\(base) × \(total)]"
  }

  /// A bracketed `net:` report's text, and its count when it is a count line.
  private static func netReport(_ text: String) -> (String, Int?)? {
    guard text.hasPrefix("[net: "), text.hasSuffix("]") else { return nil }
    let line = String(text.dropFirst().dropLast())
    if let mark = line.range(of: " × ", options: .backwards),
      let count = Int(line[mark.upperBound...])
    {
      return (String(line[..<mark.lowerBound]), count)
    }
    return (line, nil)
  }

  /// A compaction's summary as drawn, without the `<system-reminder>…</system-reminder>`
  /// blocks the claude core's summaries can lead with (its list of the tools used before
  /// the summary, escaped): markup for the model, not prose. Left in, CommonMark reads
  /// the block and everything up to the next blank line as one raw HTML block, so a
  /// summary with no blank line was drawn as source in a code box (12 Nov). Only
  /// leading blocks go; one never closed, or a summary that is nothing else, is kept.
  public static func summaryText(_ summary: String) -> String {
    let open = "<system-reminder>"
    let close = "</system-reminder>"
    var rest = Substring(summary)
    var stripped = false
    while case let trimmed = rest.drop(while: \.isWhitespace), trimmed.hasPrefix(open),
      let end = trimmed.range(of: close)
    {
      rest = trimmed[end.upperBound...]
      stripped = true
    }
    let text = rest.trimmingCharacters(in: .whitespacesAndNewlines)
    return stripped && !text.isEmpty ? text : summary
  }

  /// The line `history-done` adds above a capped replay.
  public static func omittedNote(_ omitted: Int) -> String {
    "\(omitted) earlier \(omitted == 1 ? "entry" : "entries") not shown"
  }

  /// A tool's name as MICA's live banner words it: `read-file` → `READ FILE`.
  static func bannerName(_ tool: String) -> String {
    tool.replacingOccurrences(of: "-", with: " ").uppercased()
  }

  /// The arguments a banner leads with, in order of preference.
  static let headlineArguments = ["command", "path", "url", "query"]

  /// Whether a recorded call ran unsandboxed: its `unsandboxed` argument is `true` (the
  /// tool surface, mitp 7.x), or the tool is an old `-unsandboxed` twin (an older record).
  public static func ranUnsandboxed(tool: String, arguments: [String: MicaJSONValue]) -> Bool {
    if case .bool(true)? = arguments["unsandboxed"] { return true }
    return tool.hasSuffix("-unsandboxed")
  }

  /// A call's arguments as a banner's `args`: the leading argument on the first line,
  /// every other one below it as `key: value`, keys sorted (the record's object has no
  /// order of its own).
  static func bannerArgs(_ arguments: [String: MicaJSONValue]) -> String {
    let headline = headlineArguments.first { arguments[$0]?.string != nil }
    let lead = headline.flatMap { arguments[$0]?.string }
    let rest = arguments.keys.sorted().filter { $0 != headline }.map { key in
      "\(key): \(arguments[key].map(text) ?? "")"
    }
    return ([lead].compactMap { $0 } + rest).joined(separator: "\n")
  }

  static func text(_ value: MicaJSONValue) -> String {
    switch value {
    case .string(let string): string
    case .null: "null"
    case .bool(let bool): bool ? "true" : "false"
    case .number(let number):
      number.rounded() == number && abs(number) < 1e15 ? String(Int(number)) : String(number)
    case .array(let values): "[" + values.map(text).joined(separator: ", ") + "]"
    case .object(let object):
      "{" + object.keys.sorted().map { "\($0): \(text(object[$0]!))" }.joined(separator: ", ")
        + "}"
    }
  }

  /// The note a failed tool call's row carries, live and replayed alike: `failed (exit N)`
  /// for a runner whose result says `exit code: N` (N not 0: the `exit code:` line comes
  /// second, after `cwd:`, so the first line would say nothing of the failure), else
  /// `failed: ` and the result's first non-blank line, or a bare `failed` when there is
  /// none.
  static func failureNote(_ text: String) -> String {
    if let code = exitCode(in: text), code != 0 { return "failed (exit \(code))" }
    let line = firstLine(of: text)
    return line.isEmpty ? "failed" : "failed: \(line)"
  }

  /// The note a tool call's result adds to its row, live (from `tool-result`'s
  /// `summary`) and replayed (from `tool_result`'s `content`) alike: a failure's
  /// `failureNote`; a success's first line, cut at `summaryLength` as MICA cuts the
  /// live summary, after `→ ` (`→ edited a.swift: 1 replacement, now 40 lines`: what
  /// the call did, 11 Nov). None for a runner's success (`run-shell`, the script
  /// runners: its `exit code 0` says nothing its output doesn't), or an empty one.
  public static func resultNote(tool: String, ok: Bool, text: String) -> String? {
    guard ok else { return failureNote(text) }
    if tool.hasPrefix("run-") { return nil }
    let line = firstLine(of: text)
    return line.isEmpty ? nil : "→ " + String(line.prefix(summaryLength))
  }

  /// How long MICA's live `tool-result` summary runs at most.
  public static let summaryLength = 120

  /// The exit code a runner's result opens with (before its `--- stdout ---`), nil when it
  /// has none: the replayed result's `exit code: N` line (second, after `cwd:`) and the live
  /// `tool-result` summary `exit code N`, with no colon.
  static func exitCode(in text: String) -> Int? {
    for line in text.split(separator: "\n", omittingEmptySubsequences: true).prefix(4) {
      if line.hasPrefix("---") { return nil }
      if line.hasPrefix("exit code") {
        var rest = line.dropFirst("exit code".count)
        if rest.hasPrefix(":") { rest = rest.dropFirst() }
        return Int(rest.trimmingCharacters(in: .whitespaces))
      }
    }
    return nil
  }

  private static func firstLine(of text: String) -> String {
    text.split(separator: "\n", omittingEmptySubsequences: true).first
      .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
  }
}
