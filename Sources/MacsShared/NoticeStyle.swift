import Foundation

/// Whether a notice reads as a problem (red) or a routine note (the user, 22 Oct: warnings
/// red, the rest keeps its colour).
public enum NoticeStyle {
  /// MICA's stated severity decides when there is one (fx-microharness c26a851): a
  /// `warning` or an `error` is a problem, `info` (or a value this build doesn't know)
  /// is not. With none stated (a replayed notice: the record keeps no severity) the
  /// text decides: MICA's own `[WARNING: …]` and `[ERROR: …]` forms, a leading `error`
  /// (as a leading `warning` already was: the 19 Nov survey found a replayed "error: …"
  /// grey beside a red "warning: …"), or `isWarning`'s guess.
  public static func isProblem(_ text: String, severity: String?) -> Bool {
    guard let severity else {
      return text.hasPrefix("[WARNING") || text.hasPrefix("[ERROR") || isError(text)
        || isWarning(text)
    }
    return severity == "warning" || severity == "error"
  }

  /// A notice that starts "error…", whatever the case.
  static func isError(_ text: String) -> Bool {
    text.lowercased().hasPrefix("error")
  }

  /// The fallback classifier, from the text alone: MICA's warnings arrive as harness-voice
  /// notices starting "warning…" (the `.git`-writable line among them), while the routine
  /// notes — conversation switches, resumes — don't.
  static func isWarning(_ text: String) -> Bool {
    let lowered = text.lowercased()
    return lowered.hasPrefix("warn") || lowered.contains(" warning")
  }
}
