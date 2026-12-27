import Foundation

/// Compact rows, as VS Code's compact folders (`explorer.compactFolders`; the user's pick,
/// fx-agents-arch backlog `20261111062351-quieter-sidebar`): a container showing exactly
/// one child, itself a container, shares its row with that child, the names joined
/// (`scopes / fx-isoscope`). Chains compact all the way down. The rule follows what the
/// current view shows, so a folder of three microspaces of which the view shows one
/// compacts there, and not in a view showing all three. The joined row acts as its
/// deepest container: its chevron, selection and menu are that one's.
///
/// No UI here, so both sidebars (the Mac's and the phone's) decide alike. Each brings its
/// own tree through closures.
public enum CompactRows {
  /// The containers sharing `first`'s row, outermost first: `first`, then, while the
  /// last is expanded and shows exactly one child (`shownChildren`, with nil for a leaf
  /// row such as a session, which never joins) that `canJoin` allows, that child.
  /// A collapsed container ends the chain: it shows no children to join.
  public static func chain<Node>(
    from first: Node,
    isExpanded: (Node) -> Bool,
    shownChildren: (Node) -> [Node?],
    canJoin: (_ parent: Node, _ child: Node) -> Bool
  ) -> [Node] {
    var chain = [first]
    while let last = chain.last, isExpanded(last) {
      let shown = shownChildren(last)
      guard shown.count == 1, let only = shown[0], canJoin(last, only) else { break }
      chain.append(only)
    }
    return chain
  }

  /// What goes between the joined names.
  public static let separator = " / "

  /// The joined row's leading part, for the names above the deepest (drawn quieter):
  /// `scopes / ` for `["scopes", "fx-isoscope"]`; empty for a row that joins nothing.
  public static func prefix(_ names: [String]) -> String {
    names.count < 2 ? "" : names.dropLast().joined(separator: separator) + separator
  }

  /// The joined row's whole name: `scopes / fx-isoscope`.
  public static func title(_ names: [String]) -> String {
    names.joined(separator: separator)
  }
}
