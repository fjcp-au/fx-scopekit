import Foundation

/// The log line for an audit alarm (090346): what raised it, with the seqs, so a false
/// alarm can be told from a real one after the fact. Seqs, counts and a short head hash
/// only: never an entry's body. A plain function of its inputs, so a test needs no logger.
///
/// Example: `alarm raised kind logRestarted seen 495722 head 493282 highest 495722
/// frame-head 493282 head-hash 3fa9c1d2 frame page settled direct`
public enum AuditAlarmLog {
  /// The case name of `alarm`.
  public static func kind(_ alarm: AuditAlarm) -> String {
    switch alarm {
    case .hashChanged: "hashChanged"
    case .entryMissing: "entryMissing"
    case .logRestarted: "logRestarted"
    case .firstKeptBackwards: "firstKeptBackwards"
    case .firstKeptMismatch: "firstKeptMismatch"
    case .chainBroken: "chainBroken"
    case .firstKeptPastHead: "firstKeptPastHead"
    }
  }

  /// The alarm's own numbers, as `name value` pairs.
  public static func numbers(_ alarm: AuditAlarm) -> String {
    switch alarm {
    case .hashChanged(let seq), .entryMissing(let seq), .firstKeptMismatch(let seq):
      "seq \(seq)"
    case .logRestarted(let seen, let head): "seen \(seen) head \(head)"
    case .firstKeptBackwards(let was, let now): "was \(was) now \(now)"
    case .chainBroken(let seq, let kind): "seq \(seq) break \(kind)"
    case .firstKeptPastHead(let kept, let head): "kept \(kept) head \(head)"
    }
  }

  /// One line: `alarm <event> kind <kind> <numbers> highest <n> frame-head <n> head-hash <8>
  /// frame <name>`, then `settled <how>` when given.
  /// - `event`: `raised`, `held` (a lone lower head waits for a live answer) or `settled`
  ///   (the doubt ended with no alarm), `dropped` (a doubt ended with nothing added: a
  ///   disconnect, or an alarm already held) or `cleared` (a stale restart alarm removed).
  /// - `frame`: the kind of frame being handled (`snapshot`, `page`, `appended`, `seen`,
  ///   `nano`, `hashes`, `refused`, or `timer`).
  /// - `settled`: `direct`, `late-frame`, `timed-out`, `refused`, `no-way-to-ask`,
  ///   `disconnected`.
  public static func line(
    event: String, alarm: AuditAlarm, highest: Int, head: (seq: Int, hash: String)?,
    frame: String, settled: String? = nil
  ) -> String {
    var text =
      "alarm \(event) kind \(kind(alarm)) \(numbers(alarm)) highest \(highest) "
      + "frame-head \(head.map { String($0.seq) } ?? "none") "
      + "head-hash \(head.map { String($0.hash.prefix(8)) } ?? "none") frame \(frame)"
    if let settled { text += " settled \(settled)" }
    return text
  }
}
