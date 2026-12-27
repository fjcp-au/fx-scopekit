import Foundation


/// What goes to the model for one message: its text, then the app's own lines in a `<turn-context>` block, the way a microagent's turns carry theirs.
public struct NanoModelContent: Equatable, Sendable {
  /// The message's text, then (when it has a context) the block, as separate text blocks: for Anthropic.
  public var blocks: [String]

  /// The same as one string, the text and the block joined by a blank line: for OpenAI-compatible servers, some of which take strings only.
  public var text: String { blocks.joined(separator: "\n") }
}


extension NanoMessage {
  /// The one sentence a system prompt gives to explain the block; a custom system prompt is sent untouched, without it.
  public static let contextExplanation =
    "Each message may end with a `<turn-context>` block of the app's own lines, such as `[now: …]`; use it for the date and time."

  /// What to send for this message. The context, when there is one (an empty one counts as none), is a second text block `\n<turn-context>\n…\n</turn-context>`; the leading newline is what makes a blank line between the two when they are joined.
  public var modelContent: NanoModelContent {
    guard let context, !context.isEmpty else { return NanoModelContent(blocks: [text]) }
    return NanoModelContent(blocks: [text, "\n<turn-context>\n\(context)\n</turn-context>"])
  }

  /// The `now` line of the turn context, in the format of miha's `now_line`: `[now: 2026-11-23 19:48:19+08:00 (Mon)]`, the local date and time with the offset in force then, and the weekday. Pass the phone's time zone at the moment of sending (the default is the current one).
  public static func nowLine(_ date: Date = Date(), in timeZone: TimeZone = .current) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: date)
    let offset = timeZone.secondsFromGMT(for: date)
    let minutes = abs(offset) / 60
    let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    func two(_ value: Int?) -> String { String(format: "%02d", value ?? 0) }
    return "[now: \(String(format: "%04d", parts.year ?? 0))-\(two(parts.month))-\(two(parts.day))"
      + " \(two(parts.hour)):\(two(parts.minute)):\(two(parts.second))"
      + "\(offset < 0 ? "-" : "+")\(two(minutes / 60)):\(two(minutes % 60))"
      + " (\(weekdays[((parts.weekday ?? 1) - 1) % 7]))]"
  }
}
