import Foundation

// The choices an approval offers instead of yes and no, shared by the two wires that carry
// them: MICA's `approve` gate (MicroProtocol, as `MicaChoices`) and maha's summary `pending`
// approval and its pushes (MacroHarness). Foundation only, so both can use it.

/// One choice of an approval: the id is the answer, the label is what a button says.
public struct ApprovalChoice: Equatable, Hashable, Sendable, Identifiable {
  public var id: String
  public var label: String

  public init(id: String, label: String) {
    self.id = id
    self.label = label
  }
}

/// The choices an approval offers instead of yes and no (the cold-resume gate's: Send,
/// Compact first, Clear context, Cancel). The answer is the chosen id: MICA's `approve` gate
/// takes it as its decision, maha's `decide` as `choice`. An approval with no choices keeps
/// y/N: its choices are nil.
public struct ApprovalChoices: Equatable, Hashable, Sendable {
  /// The ids of the cold-resume gate (`limits::COLD_*` on the Rust side).
  public static let send = "send"
  public static let compact = "compact"
  public static let clear = "clear"
  /// The id that declines: what a Cancel button answers, and what a plain `n` means.
  public static let cancel = "cancel"
  /// The ids of the yes/no/cancel question (mitp's `ask-yes-no`; equal to its constants).
  public static let yes = "yes"
  public static let no = "no"

  /// The yes/no/cancel question's labels by id.
  public static let yesNoLabels: [String: String] = [yes: "Yes", no: "No", cancel: "Cancel"]

  /// The choice ids of the cold-resume gate, as a set (Clear context has no button).
  public static let coldResumeIDs: Set<String> = [send, compact, clear, cancel]
  /// The choice ids of the yes/no/cancel question, as a set.
  public static let yesNoCancelIDs: Set<String> = [yes, no, cancel]

  /// The label of a choice id, for an audit entry that keeps only the id; the id itself when
  /// neither table knows it.
  public static func label(forID id: String) -> String {
    coldLabels[id] ?? yesNoLabels[id] ?? id
  }

  /// The prefix of the command a yes/no/cancel question's gate carries.
  public static let questionPrefix = "ask-yes-no: "

  /// The heading and text of an approval's card, and whether the text is plain (the body font)
  /// rather than a command (monospace). Both apps' cards use it, so they read alike.
  /// - no choices: "Approve?" and the command
  /// - the yes/no/cancel set, with a command that starts `ask-yes-no: `: "Question" and the
  ///   text after it, plain
  /// - any other choices: "Choose" and the command
  public static func card(
    command: String, choices: ApprovalChoices?
  ) -> (heading: String, text: String, plain: Bool) {
    guard let choices else { return ("Approve?", command, false) }
    if Set(choices.items.map(\.id)) == yesNoCancelIDs, command.hasPrefix(questionPrefix) {
      return ("Question", String(command.dropFirst(questionPrefix.count)), true)
    }
    return ("Choose", command, false)
  }

  /// The cold-resume gate's labels by id, for a replayed decision (the record keeps the id
  /// answered, and no choices to look its label up in) and for a button whose approval
  /// carried no labels (a push's action).
  public static let coldLabels: [String: String] = [
    send: "Send", compact: "Compact first", clear: "Clear context", cancel: "Cancel",
  ]

  /// Never empty, in the order the wire gave them.
  public let items: [ApprovalChoice]
  /// The id to highlight: the wire's `default` when it names a choice, else the first.
  public let defaultID: String

  /// Nil when `items` is empty (no choices: y/N). A `default` that names no choice reads as
  /// the first; a repeated id keeps its first appearance.
  public init?(items: [ApprovalChoice], defaultID: String? = nil) {
    var seen = Set<String>()
    let unique = items.filter { seen.insert($0.id).inserted }
    guard let first = unique.first else { return nil }
    self.items = unique
    self.defaultID = defaultID.flatMap { id in unique.contains { $0.id == id } ? id : nil } ?? first.id
  }

  /// The highlighted choice (Send, as the default button).
  public var defaultChoice: ApprovalChoice { items.first { $0.id == defaultID } ?? items[0] }

  /// The choice that declines (Cancel, as the cancel button); nil when the approval has none.
  public var cancelChoice: ApprovalChoice? { items.first { $0.id == Self.cancel } }

  /// The choice with `id`, when this approval offers it.
  public func choice(id: String) -> ApprovalChoice? { items.first { $0.id == id } }

  /// The answer for a choice: its id. Nil for one this approval doesn't offer.
  public func answer(for choice: ApprovalChoice) -> String? {
    items.contains(choice) ? choice.id : nil
  }

  /// The choices in a decoded wire object: `choices` an array of objects with a string `id`
  /// and `label` (an entry without an `id` is dropped; a missing `label` says the id), and
  /// `default`. Nil with none, so an older sender's approval stays y/N.
  public static func decode(choices: Any?, default defaultID: String?) -> ApprovalChoices? {
    let items = (choices as? [[String: Any]] ?? []).compactMap { entry -> ApprovalChoice? in
      guard let id = entry["id"] as? String, !id.isEmpty else { return nil }
      return ApprovalChoice(id: id, label: entry["label"] as? String ?? id)
    }
    return ApprovalChoices(items: items, defaultID: defaultID)
  }
}
