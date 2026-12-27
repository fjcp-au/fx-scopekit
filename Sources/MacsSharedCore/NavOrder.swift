import Foundation

/// Finder's order of names, a port of maha's `natural` (`macroharness-nav/src/order.rs`):
/// letters without regard to case, a run of digits by its value (`job-9` before `job-10`),
/// and a name that is a prefix of another first. The hub orders each `nav-level` this way, so
/// an app that merges rows of its own (an open file, say) puts them in the same place.
public enum NavOrder {
  /// `a` against `b`; names it can't tell apart are `.orderedSame`.
  public static func natural(_ a: String, _ b: String) -> ComparisonResult {
    var x = a[...].unicodeScalars
    var y = b[...].unicodeScalars
    while true {
      switch (x.first, y.first) {
      case (nil, nil): return .orderedSame
      case (nil, _): return .orderedAscending
      case (_, nil): return .orderedDescending
      case (let p?, let q?):
        let order: ComparisonResult
        if isDigit(p) && isDigit(q) {
          let m = trimmed(digits(&x))
          let n = trimmed(digits(&y))
          if m.count != n.count {
            order = m.count < n.count ? .orderedAscending : .orderedDescending
          } else {
            order = m == n ? .orderedSame : (m.lexicographicallyPrecedes(n) ? .orderedAscending : .orderedDescending)
          }
        } else {
          x = x.dropFirst()
          y = y.dropFirst()
          // Scalar by scalar, as Rust does: `String`'s own `==` and `<` would treat
          // canonically equivalent text as equal.
          let l = String(p).lowercased().unicodeScalars.map(\.value)
          let r = String(q).lowercased().unicodeScalars.map(\.value)
          order = l == r ? .orderedSame : (l.lexicographicallyPrecedes(r) ? .orderedAscending : .orderedDescending)
        }
        if order != .orderedSame { return order }
      }
    }
  }

  /// `a` before `b`: `natural`, then the keys when the names tie.
  public static func compare(
    _ a: (name: String, key: String), _ b: (name: String, key: String)
  ) -> Bool {
    switch natural(a.name, b.name) {
    case .orderedAscending: return true
    case .orderedDescending: return false
    case .orderedSame: return a.key < b.key
    }
  }

  private static func isDigit(_ s: Unicode.Scalar) -> Bool { s.value >= 48 && s.value <= 57 }

  private static func digits(_ s: inout Substring.UnicodeScalarView) -> [UInt32] {
    var run: [UInt32] = []
    while let c = s.first, isDigit(c) {
      run.append(c.value)
      s = s.dropFirst()
    }
    return run
  }

  private static func trimmed(_ run: [UInt32]) -> [UInt32] {
    Array(run.drop { $0 == 48 })
  }
}
