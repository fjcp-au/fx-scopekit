import Foundation

/// The Pacer row's state (navigation states design), from the pacer's `Pacing`:
/// Before the first figures it is Starting; Off is off; a stop for credit is Waiting on you; holding agents back is
/// Working; going on at any speed is Resting; a policy or speed this build doesn't know is
/// Unknown. The first matching row wins.
extension NavState {
  /// - Parameters:
  ///   - pacing: the `pacing` event; nil before the first.
  ///   - timeZone: for `Stopped till 18:00`.
  public static func pacer(_ pacing: Pacing?, timeZone: TimeZone = .current) -> NavState {
    guard let pacing else { return .starting }
    if pacing.policy == .off { return NavState("Off", .off) }
    if case .other? = pacing.policy { return NavState("Unknown", .unknown) }
    switch pacing.speed {
    case .stopped? where pacing.reason == .credit:
      return NavState("Stopped for credit", .waitingOnYou)
    case .slowing?:
      return NavState("Holding back", .working, words: "Slowing")
    case .stopped?:
      let resets = pacing.windows.compactMap(\.resetsAt).min()
      let words =
        resets.map {
          "Stopped till " + clock(epoch: Int($0.timeIntervalSince1970), timeZone: timeZone)
        } ?? "Stopped"
      return NavState("Holding back", .working, words: words)
    case .maximum?:
      return NavState("Not holding back", .resting, words: learning(pacing) ?? "Maximum")
    case .economy?:
      return NavState("Not holding back", .resting, words: learning(pacing) ?? "Economy")
    case .onCourse?:
      return NavState("Not holding back", .resting, words: learning(pacing) ?? "On course")
    case .other?, nil:
      return NavState("Unknown", .unknown)
    }
  }

  private static func learning(_ pacing: Pacing) -> String? {
    pacing.reason == .learning ? "Learning" : nil
  }
}
