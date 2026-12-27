import Foundation


/// Compaction for an agent that runs on the phone on an API provider: the model summarizes the conversation, and the record opens a new segment that starts with the summary.
///
/// The phone's default threshold is 150k tokens (the `compact-at-tokens` setting). A failed compaction opens no segment: the record is as it was.
public enum NanoCompactor {
  public static let defaultThreshold = 150_000
  /// How many of the latest messages stay word for word.
  public static let defaultKeepRecent = 4
  /// The summary's token limit.
  public static let summaryMaxTokens = 4096

  public static let summaryRequest =
    "This conversation is being continued with a limited context window. Summarize the conversation above for handoff to the next instance of the assistant. Keep, tersely: the user's goals, decisions made, file paths created or modified, commands run and their outcomes, errors and their resolutions, and anything still pending. Facts, not prose. The most recent messages stay in the context verbatim after your summary, so cover them only briefly. Output only the summary text."

  /// Whether the conversation has grown to the threshold: the input tokens of the last answer, as the provider reported them. An answer with no figure never triggers one.
  public static func needsCompaction(
    lastInputTokens: Int?, threshold: Int = defaultThreshold
  ) -> Bool {
    guard let lastInputTokens, threshold > 0 else { return false }
    return lastInputTokens >= threshold
  }

  /// The input tokens of the last answer of the current segment that has them, from its `usage`.
  public static func lastInputTokens(of entries: [NanoSegmentEntry]) -> Int? {
    for entry in entries.reversed() where entry.kind == "assistant" {
      if let figures = entry.fields["usage"] as? [String: Any], let input = figures["input"] as? Int {
        return input
      }
    }
    return nil
  }

  /// Asks the provider for the summary and opens the next segment. Returns the new segment's file name, or nil when the conversation has nothing to summarize (no messages).
  ///
  /// Throws the provider's `NanoError` when the request fails, and `NanoError.network` when the summary comes back cut off or empty; the record is untouched then.
  @discardableResult
  public static func compact(
    id: String, in store: NanoRecordStore, client: any NanoProviderClient, apiKey: String?,
    keepRecent: Int = defaultKeepRecent
  ) async throws -> String? {
    var conversation = try store.conversation(id: id)
    guard !conversation.messages.isEmpty else { return nil }
    let (_, entries) = try store.current(id: id)
    let before = lastInputTokens(of: entries)
    conversation.messages.append(.user(summaryRequest))
    let answer = await NanoAnswer.collect(
      client.stream(
        conversation, apiKey: apiKey, options: NanoOptions(maxTokens: summaryMaxTokens)))
    if let error = answer.error { throw error }
    let summary = answer.text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !answer.cutOff, !summary.isEmpty else {
      throw NanoError.network("the summary did not come")
    }
    return try store.compact(id: id, summary: summary, keepRecent: keepRecent, preTokens: before)
  }
}
