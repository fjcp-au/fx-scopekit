import SwiftUI
import Testing

@testable import MacsShared
@testable import MacsSharedSwiftUI
@testable import MacsSharedCore

/// `CallNetworkView`'s open state: its own `@State`, or the caller's binding. A button press
/// can't be driven from a test, so the chevron's action is `toggleExpanded()`, which the
/// tests call; what the view then draws is read back by rendering it.
@MainActor
struct CallNetworkExpandedTests {
  private static let network = CallNetwork([
    NetReport(call: "c1", verdict: .allowed, host: "api.github.com", port: 443, count: 7),
    NetReport(call: "c1", verdict: .allowed, host: "uploads.github.com", port: 443, count: nil),
  ])

  /// A stand-in for the store macs keeps the open state in.
  private final class Store: @unchecked Sendable {
    var open: Bool
    init(_ open: Bool) { self.open = open }
    var binding: Binding<Bool> { Binding(get: { self.open }, set: { self.open = $0 }) }
  }

  /// A row over the store, with a binding made for it, as a host makes one on each cell
  /// update. (One `Binding(get:set:)` reused for renders in separate graphs showed a stale
  /// value in a test, so each render gets its own.)
  private func row(_ store: Store) -> CallNetworkView {
    CallNetworkView(Self.network, rowUnsandboxed: false, expanded: store.binding)
  }

  private func height<V: View>(_ view: V) -> Int? {
    ImageRenderer(content: view.frame(width: 400)).cgImage?.height
  }

  @Test func withNoBindingItKeepsItsOwnStateAsBefore() {
    let closed = CallNetworkView(Self.network, rowUnsandboxed: false)
    let open = CallNetworkView(Self.network, rowUnsandboxed: false, expanded: true)
    // (Its `@State` can't be read outside a render, so the heights tell.)
    let closedHeight = height(closed)
    #expect(closedHeight != nil)
    #expect((height(open) ?? 0) > (closedHeight ?? 0), "open shows the report lines")
  }

  @Test func theRowFollowsABindingBothWays() {
    let store = Store(false)
    let closedHeight = height(row(store))
    #expect(closedHeight != nil)
    #expect(!row(store).expanded)

    // The store changes: the row follows it.
    store.open = true
    #expect(row(store).expanded)
    #expect((height(row(store)) ?? 0) > (closedHeight ?? 0), "opened from outside")

    // The row's chevron writes the store.
    row(store).toggleExpanded()
    #expect(!store.open, "the chevron closed the caller's state")
    #expect(height(row(store)) == closedHeight, "and the row is closed again")
    row(store).toggleExpanded()
    #expect(store.open, "and opened it")
  }

  @Test func aBindingIsTheOnlyStateSoAFreshViewComesBackOpen() {
    // What unmounting does: the view is gone, and a new one reads the store.
    let store = Store(true)
    let open = height(CallNetworkView(Self.network, rowUnsandboxed: false, expanded: true))
    #expect(open != nil)
    #expect(height(row(store)) == open, "it comes back open, as tall as an open row")
    store.open = false
    #expect(height(row(store)) != open, "and closed when the store says so")
  }
}
