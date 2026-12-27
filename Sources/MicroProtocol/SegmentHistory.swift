import Foundation

/// A conversation's history as read from its newest segment file, for a transcript with
/// no MICA to replay it: a file session's agent asleep (fx-agents-arch's file sessions
/// design: "asleep shows the history, read from its files"). The segment's format is
/// fx-microharness's `docs/segment-format.md`: a header line, then one record entry per
/// line.
public enum SegmentHistory {
  /// The outputs a replay of the segment `text` would have brought: a whole replay
  /// (`request`) of its last `keeping` entries, the rest counted as omitted. Lines that
  /// aren't entries (the header, a torn last line) are skipped.
  public static func outputs(
    segment text: String, conversation: String, keeping: Int = 300
  ) -> [MicaOutput] {
    let entries = Self.entries(segment: text)
    let kept = entries.suffix(max(0, keeping))
    return [.message(.historyBegin(conversation: conversation, reason: .request))]
      + kept.map { .message(.history($0)) }
      + [.message(.historyDone(omitted: entries.count - kept.count))]
  }

  /// The outputs a replay of `entries` (oldest first) would have brought, for entries got
  /// some other way than from the file: a harness's `history-page`s (mitp `docs/browse.md`).
  /// `omitted` is how many older entries there are that `entries` leaves out.
  public static func outputs(
    entries: [MicaRecordEntry], conversation: String, omitted: Int = 0
  ) -> [MicaOutput] {
    [.message(.historyBegin(conversation: conversation, reason: .request))]
      + entries.map { .message(.history($0)) }
      + [.message(.historyDone(omitted: omitted))]
  }

  /// The record entry on `json`, a compact JSON object (a `history-page`'s entry); nil
  /// when it isn't one.
  public static func entry(json: String) -> MicaRecordEntry? {
    (try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
      .flatMap { MicaRecordEntry(object: $0) }
  }

  /// The record entries of the segment `text`, in order.
  public static func entries(segment text: String) -> [MicaRecordEntry] {
    text.split(separator: "\n").compactMap { line in
      guard
        let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
        object["format"] == nil
      else { return nil }
      return MicaRecordEntry(object: object)
    }
  }
}
