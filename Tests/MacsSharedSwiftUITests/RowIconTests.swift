import MacsShared
import MacsSharedCore
import Testing

@testable import MacsSharedSwiftUI

@MainActor
struct RowIconTests {
  private let look = RowIconLook(shape: .cog, tone: .idle)

  @Test func theViewGetsTheBackgroundAndTopSpeed() {
    let view = RowIconView(size: 16)
    RowIcon(look: look, background: .white, topSpeed: SpinnerPhysics.shellSpeed).apply(to: view)
    #expect(view.background == .white)
    #expect(view.icon.topSpeed == SpinnerPhysics.shellSpeed)
  }

  @Test func theDefaultsAreNoBackgroundAndFullSpeed() {
    let view = RowIconView(size: 16)
    RowIcon(look: look).apply(to: view)
    #expect(view.background == nil)
    #expect(view.icon.topSpeed == SpinnerPhysics.fullSpeed)
  }
}
