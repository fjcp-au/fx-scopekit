import Foundation
import MacsSharedCore
import MicroProtocol

/// One row of the simplified transcript (UX wave 4, item `20261123215721`), as macs and isos
/// draw it without redoing the choices: the user's words in their bubble, a reply as rendered
/// markdown, everything else one plain `TranscriptLine`, and the few dividers that mark a real
/// event. The approval and question cards are not rows: they come from the transcript's `gate`.
///
/// - **`hover`:** the text of the row's tooltip (a touch and hold on the phone): its date and
///   time (`yyyy-MM-dd HH:mm:ssxxx`) when it has one, and for the last row of a turn the turn's
///   usage line instead (`3 requests · 12.3k in (40 cached) · 789 out · … · 2026-11-09
///   17:15:42+11:00`: the tokens, the cache figures and when the turn ended). Nil for a row
///   with neither.
/// - **`entry`:** the transcript entry the row comes from, nil for a divider that comes from none
///   (a new day). The hook for the arguments and output that leave the transcript (item
///   `20261125131708`): `MicaTranscript.callDetail(forEntry:)` has the call's arguments and
///   output, and a tool line with no other action carries `showCallDetails`.
public struct TranscriptRow: Equatable, Identifiable, Sendable {
  public enum Kind: Equatable, Sendable {
    /// What the human said, in the solid bubble; `context` is the editor chip's words
    /// (`EditorViews.swift · lines 42–48`) when the line carried one.
    case human(String, context: String?)
    /// A reply, as markdown.
    case answer(String)
    /// Any other row: a call, a network report, a notice, a compaction, a shell command.
    case line(TranscriptLine)
    /// Text a program or a file produced, for the human to read as it is (item 084235): a
    /// card under the call's line, headed `label`, drawn as `show.format` says, its links
    /// resolved against `show.base`. Open to start with, and it collapses.
    case shown(label: String, ShownText)
    /// A real event, as one quiet line with a hairline to its right: `attached 07:52`,
    /// `restarted 08:10`, `Conversation tabs (new)`, `Thu 26 Nov` (a new day).
    case divider(String)
  }

  /// Unique in the list; the entry's id, with a suffix for a call's extra lines
  /// (`12.network`, `12.blocked.0`) and for a day divider (`12.day`).
  public var id: String
  public var entry: Int?
  public var kind: Kind
  public var hover: String?

  public init(id: String, entry: Int?, kind: Kind, hover: String? = nil) {
    self.id = id
    self.entry = entry
    self.kind = kind
    self.hover = hover
  }
}

/// The transcript's entries as `TranscriptRow`s, the one set of choices for both apps.
///
/// - **Gone from the flow:** the progress line (`Compacting…`, the bar is in the header), the
///   turn's usage line (it is the hover of the turn's last row), a call's arguments and output
///   (item `20261125131708`: one click away, `showCallDetails`), the separate editor-context chip (folded into the human row).
/// - **One line per call,** whatever repeats: a tool by its name (`read-file: Sources/a.swift`,
///   the path cut in the middle, a click opens the file), a shell command (`run-shell: git
///   status`, a click goes to its shell at that command), `run-shell-unsandboxed:` said in
///   words; `failed (exit N)` ends a failed call's line. A call's network follows as its
///   own lines: `Network: host/…` once for the hosts it reached, `Blocked: host:port  reason`
///   for each refusal.
/// - **Notices** are `Note: …`; a compaction is `Compacted: 266,842 → 5,623 tokens, summary`
///   (a click opens the summary, when there is one); the "N earlier entries not shown" note is
///   `Note: …` with the click that asks for them.
/// - **Dividers:** the replay's end (`attached 07:52`), a `[resumed: …]` note (`resumed`), a restart, a
///   conversation switch, and a new day (between two rows whose times fall on different days).
public enum TranscriptRows {
  /// The rows for `transcript`'s entries, times shown in `timeZone`.
  @MainActor
  public static func rows(
    of transcript: MicaTranscript, timeZone: TimeZone = .current
  ) -> [TranscriptRow] {
    rows(
      entries: transcript.entries, omittedNoteID: transcript.omittedNoteID,
      compaction: { transcript.compaction(forEntry: $0) },
      network: { transcript.network(forEntry: $0) },
      shellRun: { transcript.shellRun(forEntry: $0) }, timeZone: timeZone)
  }

  /// The rows for `entries`, with the side tables a transcript keeps beside them.
  public static func rows(
    entries: [MicaTranscript.Entry], omittedNoteID: Int? = nil,
    compaction: (Int) -> CompactionSummary? = { _ in nil },
    network: (Int) -> CallNetwork? = { _ in nil },
    shellRun: (Int) -> ShellRun? = { _ in nil }, timeZone: TimeZone = .current
  ) -> [TranscriptRow] {
    let calendar = DateTextCache.calendar(in: timeZone)
    var rows: [TranscriptRow] = []
    var lastDay: Date?
    // the calls that asked and wait for their decision, oldest first: their row ids
    var asking: [(row: String, unsandboxed: Bool)] = []
    var index = 0
    while index < entries.count {
      let entry = entries[index]
      index += 1
      var produced: [TranscriptRow] = []
      let stamp = entry.at.map { TurnUsage.stamp($0, in: timeZone) }
      // a call's extra lines (its network) carry no tooltip: the call's own line does
      func add(_ kind: TranscriptRow.Kind, suffix: String? = nil) {
        produced.append(
          TranscriptRow(
            id: suffix.map { "\(entry.id).\($0)" } ?? "\(entry.id)", entry: entry.id, kind: kind,
            hover: suffix == nil && !kind.isDivider ? stamp : nil))
      }
      func line(_ line: TranscriptLine) { add(.line(line)) }
      func time(_ word: String) -> String {
        guard let at = entry.at else { return word }
        return word + " " + clock(at, in: timeZone)
      }

      switch entry.content {
      case .submission(let text):
        var context: String?
        if index < entries.count, case .editorContext(let chip) = entries[index].content {
          context = chip
          index += 1
        }
        add(.human(text, context: context))
      case .harnessLine(let text, _):
        line(TranscriptLine(label: "Note", detail: text))
      case .editorContext(let chip):
        line(TranscriptLine(label: "Context", detail: chip))
      case .decision(let label):
        // each decision answers the oldest call that asked (calls in one block come before their
        // decisions); a declined call ran nowhere, so its triangle goes (a comment may follow
        // "Denied")
        if !asking.isEmpty {
          let asked = asking.removeFirst()
          if label.hasPrefix("Denied"), asked.unsandboxed,
            let at = rows.lastIndex(where: { $0.id == asked.row }),
            case .line(var call) = rows[at].kind
          {
            call.unsandboxed = false
            rows[at].kind = .line(call)
          }
        }
        line(TranscriptLine(label: "Approval", detail: label))
      case .answer(let text):
        add(.answer(text))
      case .shown(let label, let show):
        add(.shown(label: label, show))
      case .notice(let text, _, let severity):
        if let summary = compaction(entry.id) ?? CompactionSummary(notice: text) {
          line(compactionLine(summary))
        } else if text.hasPrefix(TurnContext.resumedNotePrefix) {
          add(.divider(time("resumed")))
        } else if text.hasPrefix(TurnContext.restartNotePrefix) {
          add(.divider(time("restarted")))
        } else if let net = NetNotice(text) {
          let problem = net.isProblem(severity: severity?.rawValue)
          let report = String(net.line.dropFirst("net: ".count))
          line(
            TranscriptLine(
              label: problem ? "Blocked" : "Network", detail: report, isProblem: problem))
        } else {
          line(
            TranscriptLine(
              label: "Note", detail: text,
              isProblem: NoticeStyle.isProblem(text, severity: severity?.rawValue)))
        }
      case .tool(let name, let args, let attention, let log, let arguments):
        let calls = toolLines(
          name: name, args: args, arguments: arguments, attention: attention, log: log,
          network: network(entry.id), run: shellRun(entry.id), sandboxed: entry.sandboxed,
          entry: entry.id)
        for (suffix, call) in calls {
          add(.line(call), suffix: suffix)
        }
        // the call's own line is the first one produced, and the next decision answers it; only
        // a call that asks gets a decision (a script on the host never asks), so this goes by
        // the attention and the call's own argument, not by where MICA's flag says it ran
        let asks =
          attention == .stop
          || MicaReplay.ranUnsandboxed(
            tool: ToolFormat.normalized(name), arguments: arguments ?? [:])
        if asks {
          asking.append((row: "\(entry.id)", unsandboxed: calls.first?.line.unsandboxed == true))
        }
      case .progress:
        break
      case .shell(let command, _, _, let code):
        let run = shellRun(entry.id)
        var shell = TranscriptLine(label: "Shell", detail: command)
        if let run { shell.action = .goToShell(shell: run.shell, run: run.id) }
        if let code, code != 0 { shell.failure = "failed (exit \(code))" }
        line(shell)
      case .stray(let text):
        line(TranscriptLine(label: "Note", detail: text))
      case .diagnostic(let text):
        line(TranscriptLine(label: "stderr", detail: text))
      case .status(let text):
        var note = TranscriptLine(label: "Note", detail: text)
        if entry.id == omittedNoteID { note.action = .showEarlier }
        line(note)
      case .historyEnd:
        // the replay's end shows on every attach (a Mac relaunch, a phone reconnecting), so it
        // says `attached`; `resumed` is for the `[resumed: …]` note, an agent that was cut off
        add(.divider(time("attached")))
      case .conversationDivider(let id, let fresh):
        add(.divider(MicaTranscript.dividerLabel(id: id, fresh: fresh)))
      case .turnUsage(let usage):
        // the tooltip of the turn's last row, not a line of its own (a turn that drew no row
        // puts it on the previous turn's: rare, and its usage line ends in its own time)
        if let last = rows.lastIndex(where: { !$0.isDivider }) {
          rows[last].hover = usage.summary
        }
      }

      guard !produced.isEmpty else { continue }
      // two event dividers in a row that open with the same word are one (`resumed` twice); a
      // conversation switch is each its own
      if case .divider(let words)? = produced.first?.kind,
        case .divider(let before)? = rows.last?.kind,
        let word = words.split(separator: " ").first,
        ["attached", "resumed", "restarted"].contains(word),
        word == before.split(separator: " ").first
      {
        continue
      }
      if let at = entry.at {
        let day = calendar.startOfDay(for: at)
        if let previous = lastDay, previous != day {
          rows.append(
            TranscriptRow(
              id: "\(entry.id).day", entry: nil, kind: .divider(dayWords(at, in: timeZone))))
        }
        lastDay = day
      }
      rows += produced
    }
    return rows
  }

  // MARK: Lines

  /// `Compacted: 266,842 → 5,623 tokens, summary`; a click opens the summary when there is one.
  static func compactionLine(_ summary: CompactionSummary) -> TranscriptLine {
    var detail = summary.figures ?? ""
    if summary.canExpand { detail += (detail.isEmpty ? "" : ", ") + "summary" }
    return TranscriptLine(
      label: "Compacted", detail: detail, action: summary.canExpand ? .showCompaction(summary) : nil)
  }

  /// A call's lines: the call's own (suffix nil), then its network.
  static func toolLines(
    name: String, args: String, arguments: [String: MicaJSONValue]? = nil,
    attention: ToolAttention, log: [String], network: CallNetwork?, run: ShellRun?,
    sandboxed: Bool? = nil, entry: Int? = nil
  ) -> [(suffix: String?, line: TranscriptLine)] {
    let normal = ToolFormat.normalized(name)
    var line = TranscriptLine(
      label: toolLabel(name: name, attention: attention),
      detail: ToolFormat.headline(tool: name, args: args))
    if let failed = log.last(where: { $0 == "failed" || $0.hasPrefix("failed") }) {
      line.failure = failed
    }
    // MICA's `sandboxed` flag when it sent one (it counts scripts and the always-host tools);
    // else the call's own `unsandboxed: true` (or an old `-unsandboxed` twin); never the
    // attention, which is also `.stop` for a sandboxed call that asks; a call the user declined
    // ran nowhere
    let ranOutside =
      sandboxed.map { !$0 } ?? MicaReplay.ranUnsandboxed(tool: normal, arguments: arguments ?? [:])
    line.unsandboxed = ranOutside && !log.contains { $0.hasPrefix("user declined to run") }
    if let run {
      // whatever the tool's name: `run-shell`, `shell-wait`, `shell-interrupt` all lead to
      // the shell they act on
      line.action = .goToShell(shell: run.shell, run: run.id)
    } else if isFileTool(normal), isPath(line.detail) {
      line.cut = .middle
      line.action = .openFile(path: line.detail)
    } else if let entry {
      // any other call opens its details (arguments and output)
      line.action = .showCallDetails(entry: entry)
    }
    var lines: [(suffix: String?, line: TranscriptLine)] = [(suffix: nil, line: line)]
    if let network { lines += networkLines(network) }
    return lines
  }

  /// A call's name as its line says it: the tool's own, lowercase with hyphens; the unsandboxed
  /// twin said in words (`run-shell-unsandboxed`, `fetch-url-unsandboxed`).
  static func toolLabel(name: String, attention: ToolAttention) -> String {
    let normal = ToolFormat.normalized(name)
    let twin = attention == .stop || normal.hasSuffix("-unsandboxed")
    if let web = ToolFormat.webTool(name) {
      return (web == .fetch ? "fetch-url" : "web-search") + (twin ? "-unsandboxed" : "")
    }
    if normal == "run-shell", attention == .stop { return "run-shell-unsandboxed" }
    return normal
  }

  /// The tools whose detail is a file: their line cuts in the middle and a click opens the
  /// file. Any other tool's detail (`git-switch: feat/x`, a mail address, a slash command) is
  /// cut at its tail and goes nowhere. The `-unsandboxed` twin counts as its tool.
  static let fileTools: Set<String> = [
    "read-file", "write-file", "edit-file", "read-binary", "open-file-viewer", "open-file-editor",
  ]

  static func isFileTool(_ normalized: String) -> Bool {
    var name = normalized
    if name.hasSuffix("-unsandboxed") { name = String(name.dropLast("-unsandboxed".count)) }
    return fileTools.contains(name)
  }

  /// Whether a detail is a path a click can open (the one test of a headline's shape; the apps' link function resolves it).
  static func isPath(_ detail: String) -> Bool {
    !detail.isEmpty && !detail.contains(" ") && !detail.contains("\n")
      && (detail.contains("/") || detail.hasPrefix("~/"))
  }

  /// `Network: host/…, other:8443/…` once for the hosts reached, then a `Blocked:` line for
  /// each distinct refusal (`Blocked: github.com:443  not in the network rules`), and a red
  /// `Network:` line for any other proxy failure.
  static func networkLines(_ network: CallNetwork) -> [(suffix: String?, line: TranscriptLine)] {
    var lines: [(suffix: String?, line: TranscriptLine)] = []
    let hosts = network.allowedHosts.map { "\($0.host)/…" }
    if !hosts.isEmpty {
      lines.append(
        (
          suffix: "network",
          line: TranscriptLine(label: "Network", detail: hosts.joined(separator: ", "))
        ))
    }
    var seen: Set<String> = []
    for run in network.runs where run.report.verdict != .allowed {
      let report = run.report
      let line: TranscriptLine
      switch report.verdict {
      case .denied where report.webReadCapWords != nil:
        line = TranscriptLine(
          label: "Web read", detail: report.webReadCapWords ?? "", isProblem: true)
      case .reported:
        line = TranscriptLine(label: "Web read", detail: report.webReadReportedWords)
      case .denied:
        line = TranscriptLine(
          label: "Blocked", detail: report.endpoint,
          reason: report.rule != nil
            ? "not in the network rules" : (report.reason ?? "denied by the proxy"),
          isProblem: true)
      case .fatal:
        line = TranscriptLine(
          label: "Network", detail: "proxy failed" + (report.reason.map { ": \($0)" } ?? ""),
          isProblem: true)
      case .allowed:
        continue
      case .other(let verdict):
        line = TranscriptLine(
          label: "Network",
          detail: (verdict == "warning" ? "proxy warning" : "proxy: \(verdict)")
            + (report.host == nil ? "" : " (\(report.endpoint))")
            + (report.reason.map { " — \($0)" } ?? ""),
          isProblem: true)
      }
      guard seen.insert(line.text).inserted else { continue }
      lines.append((suffix: "blocked.\(seen.count - 1)", line: line))
    }
    return lines
  }

  // MARK: Time words

  /// `07:52`, in `timeZone`.
  static func clock(_ date: Date, in timeZone: TimeZone) -> String {
    format(date, "HH:mm", timeZone)
  }

  /// `Thu 26 Nov`, in `timeZone`.
  static func dayWords(_ date: Date, in timeZone: TimeZone) -> String {
    format(date, "EEE d MMM", timeZone)
  }

  private static func format(_ date: Date, _ pattern: String, _ timeZone: TimeZone) -> String {
    DateTextCache.string(date, pattern: pattern, in: timeZone)
  }
}

extension TranscriptRow.Kind {
  /// A divider: it carries no tooltip of its own, and a turn's usage line never lands on one.
  var isDivider: Bool {
    if case .divider = self { true } else { false }
  }
}

extension TranscriptRow {
  var isDivider: Bool { kind.isDivider }
}
