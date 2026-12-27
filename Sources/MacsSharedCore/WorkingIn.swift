import Foundation

/// The words of the list's Working In column (item 102545): where an agent works, said
/// from its home, since its row stays at home. Macs and isos share them.
///
/// Every path ends with `/`: these are always folders, as the suite writes them.
///
/// - **Below its home:** `./` and the rest of the path (`./src/views/`).
/// - **Elsewhere in the microspace:** `$/` and the path from the root (`$/docs/plans/`);
///   the root itself is `$/`.
/// - **At its home, or no home known:** nil, a blank cell.
public enum WorkingIn {
  /// The words for an agent with `package`, `home` and working directory `cwd`, read as
  /// the home being the package's folder, else `home`; nil at home, with no home, or with no
  /// working directory.
  public static func words(package: String?, home: String?, cwd: String?) -> String? {
    guard let homeForm = WorkdirTree.homeForm(package: package, home: home),
      let cwdForm = cwd.flatMap(WorkdirForm.normalise), cwdForm != homeForm
    else { return nil }
    return words(home: WorkdirTree.key(homeForm), directory: WorkdirTree.key(cwdForm))
  }

  /// The words for `directory` seen from `home`, both in `WorkdirTree.key(_:)`'s form (nil
  /// for the root), which differ.
  static func words(home: String?, directory: String?) -> String {
    guard let directory else { return "$/" }
    guard let home else { return "./" + directory + "/" }
    guard directory.hasPrefix(home + "/") else { return "$/" + directory + "/" }
    return "./" + directory.dropFirst(home.count + 1) + "/"
  }

  /// `words` cut to fit (`fits`): whole when they fit, else cut in the middle, keeping the
  /// start (`./` or `$/` and as many leading folders as fit) and the last folder, with `…`
  /// between (`$/docs/…/plans/`). When even `$/…/plans/` doesn't fit, that is returned, for
  /// the label to cut further.
  public static func fitted(_ words: String, fits: (String) -> Bool) -> String {
    guard !fits(words), words.count > 2 else { return words }
    let start = String(words.prefix(2))
    let folders = words.dropFirst(2).split(separator: "/").map(String.init)
    guard folders.count >= 2, let last = folders.last else { return words }
    for kept in stride(from: folders.count - 2, through: 1, by: -1) {
      let candidate = start + folders.prefix(kept).joined(separator: "/") + "/…/" + last + "/"
      if fits(candidate) { return candidate }
    }
    return start + "…/" + last + "/"
  }
}
