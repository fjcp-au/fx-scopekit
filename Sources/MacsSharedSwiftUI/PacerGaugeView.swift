import MacsSharedCore
import SwiftUI

/// The Pacer row's icon (the user's choice, navigation states design): the dotted gauge symbol.
/// Off is the outline symbol; on is a solid disc the outline ring's size, in the look's tone,
/// with the dots and needle cut out of it. No badge.
public struct PacerGaugeView: View {
  public static let symbolName = "gauge.with.dots.needle.33percent"
  /// The disc as a share of the symbol image's shorter side: a little larger than the outline ring.
  static let ringShare = 1.03
  /// The cut-out's share of the disc: the symbol's inside, less a thin ring of the disc.
  static let cutShare = 0.78

  public var look: NavLook
  public var textStyle: Font.TextStyle

  public init(look: NavLook, textStyle: Font.TextStyle = .body) {
    self.look = look
    self.textStyle = textStyle
  }

  public var body: some View {
    let symbol = Image(systemName: Self.symbolName).font(.system(textStyle, weight: .medium))
    if look.filled {
      symbol.hidden().overlay {
        GeometryReader { box in
          let side = min(box.size.width, box.size.height) * Self.ringShare
          ZStack {
            Circle().fill(look.tone.color).frame(width: side, height: side)
            symbol.blendMode(.destinationOut)
              .mask(Circle().frame(width: side * Self.cutShare, height: side * Self.cutShare))
          }
          .compositingGroup()
          .frame(width: box.size.width, height: box.size.height)
        }
      }
    } else {
      symbol.foregroundStyle(look.tone.color)
    }
  }
}
