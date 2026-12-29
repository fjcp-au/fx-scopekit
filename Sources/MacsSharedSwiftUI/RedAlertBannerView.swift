import MacsSharedCore
import SwiftUI

/// The one Red Alert banner (item 093438), drawn above every pane in macs and isos alike: the
/// topic, the start time in the device zone, how many agents are held, and two buttons. Each button
/// shows at once that it was heard, with a spinner until the hub answers.
public struct RedAlertBannerView: View {
  public var banner: RedAlertBanner
  public var letAllGo: () -> Void
  public var end: () -> Void

  public init(
    banner: RedAlertBanner, letAllGo: @escaping () -> Void, end: @escaping () -> Void
  ) {
    self.banner = banner
    self.letAllGo = letAllGo
    self.end = end
  }

  public var body: some View {
    HStack(spacing: 10) {
      VStack(alignment: .leading, spacing: 2) {
        Text(banner.alert.bannerTitle).font(.headline).lineLimit(2)
        Text(banner.alert.bannerDetail).font(.caption)
      }
      Spacer(minLength: 8)
      button("Let all go", .letAllGo, letAllGo)
      button("End", .off, end)
    }
    .foregroundStyle(.white)
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(Color.red)
    .accessibilityElement(children: .contain)
  }

  private func button(_ title: String, _ action: RedAlertAction, _ run: @escaping () -> Void)
    -> some View
  {
    Button(action: run) {
      HStack(spacing: 6) {
        if banner.showsSpinner(for: action) { ProgressView().controlSize(.small) }
        Text(title)
      }
    }
    .buttonStyle(.bordered)
    .tint(.white)
    .disabled(!banner.buttonsEnabled)
  }
}
