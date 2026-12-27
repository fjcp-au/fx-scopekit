import MacsSharedCore
import SwiftUI

/// A tool call's network reports, under its row (backlog
/// `20261111051852-network-activity-display`, the user's go of 12 Nov): one quiet line
/// naming the hosts it reached, `Network: api.github.com × 7, uploads.github.com`,
/// whose chevron opens each allowed report; then each refusal as a short warning,
/// `Refused github.com:443 — not in the sandbox's network rules`; it has no Copy Rule
/// button now (the apps dropped it: macs 1.192.0). Each report shows once:
/// a refusal is its warning only, and a call that reached nothing has no quiet line
/// (13 Nov). For the Mac and the phone.
///
/// Whether the list is open is the view's own `@State` unless the caller passes
/// `expanded:` a binding, which then holds it: a host that unmounts rows off screen (macs's
/// table cells) keeps the open state on its side, so a row mounted again comes back open.
public struct CallNetworkView: View {
  let network: CallNetwork
  /// The row already says it's unsandboxed: the lines don't repeat it.
  let rowUnsandboxed: Bool
  /// Its own open state, used when the caller gave no binding.
  @State private var ownExpanded: Bool
  /// The caller's open state; when set, `ownExpanded` is never read.
  private let outsideExpanded: Binding<Bool>?

  public init(_ network: CallNetwork, rowUnsandboxed: Bool, expanded: Bool = false) {
    self.network = network
    self.rowUnsandboxed = rowUnsandboxed
    _ownExpanded = State(initialValue: expanded)
    outsideExpanded = nil
  }

  /// The open state is the caller's: the row reads and writes `expanded`, and keeps none of
  /// its own, so unmounting it loses nothing. (No default: `init(_:rowUnsandboxed:)` stays
  /// the one with its own state.)
  public init(_ network: CallNetwork, rowUnsandboxed: Bool, expanded: Binding<Bool>) {
    self.network = network
    self.rowUnsandboxed = rowUnsandboxed
    _ownExpanded = State(initialValue: false)
    outsideExpanded = expanded
  }

  /// Whether the report lines show: the caller's value when it gave one, else the view's own.
  var expanded: Bool { outsideExpanded?.wrappedValue ?? ownExpanded }

  /// What the chevron does: writes the caller's binding when there is one.
  func toggleExpanded() {
    if let outsideExpanded {
      outsideExpanded.wrappedValue.toggle()
    } else {
      ownExpanded.toggle()
    }
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      if let headline = network.summary {
        quietLine(headline)
      }
      ForEach(Array(network.problems.enumerated()), id: \.offset) { _, problem in
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Image(systemName: "exclamationmark.triangle")
          Text(problem.text + (problem.total > 1 ? " × \(problem.total)" : ""))
        }
        .font(.caption)
        .foregroundStyle(.red)
        .padding(.leading, 14)
      }
    }
  }

  /// The hosts reached, its chevron opening each allowed report.
  @ViewBuilder private func quietLine(_ headline: String) -> some View {
    Button {
      toggleExpanded()
    } label: {
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Image(systemName: expanded ? "chevron.down" : "chevron.right")
          .font(.caption2).frame(width: 10)
        Image(systemName: "network")
        Text(headline)
      }
      .font(.caption)
      .foregroundStyle(.secondary)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    if expanded {
      VStack(alignment: .leading, spacing: 1) {
        ForEach(Array(network.lines(rowUnsandboxed: rowUnsandboxed).enumerated()), id: \.offset) {
          _, line in
          Text(line)
        }
      }
      .font(.system(.caption, design: .monospaced))
      .foregroundStyle(.secondary)
      .padding(.leading, 28)
    }
  }
}
