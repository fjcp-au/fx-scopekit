import MacsSharedCore
import Testing

/// Finder's order, as maha's `natural` (the same list as its test in `order.rs`).
struct NavOrderTests {
  @Test func namesSortWithoutCaseAndNumbersByValue() {
    let names = ["job-10", "Beta", "job-9", "alpha", "job-09x", "job"]
    let sorted = names.sorted { NavOrder.compare((name: $0, key: $0), (name: $1, key: $1)) }
    #expect(sorted == ["alpha", "Beta", "job", "job-9", "job-09x", "job-10"])
    #expect(NavOrder.natural("Notes", "notes") == .orderedSame)
  }

  @Test func edgeCases() {
    #expect(NavOrder.natural("a01", "a1") == .orderedSame)
    #expect(NavOrder.natural("É", "é") == .orderedSame)
    #expect(NavOrder.natural("", "a") == .orderedAscending)
    #expect(NavOrder.natural("a", "") == .orderedDescending)
    #expect(NavOrder.compare((name: "a01", key: "a"), (name: "a1", key: "b")))
  }

  @Test func aTieGoesByKey() {
    #expect(NavOrder.compare((name: "Notes", key: "a"), (name: "notes", key: "b")))
    #expect(!NavOrder.compare((name: "notes", key: "b"), (name: "Notes", key: "a")))
  }
}
