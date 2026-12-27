import Testing

@testable import MicroProtocol

/// A token count's short form: one decimal only under 10k, decided by the rounded value.
struct TokenCountFormatTests {
  @Test(arguments: [
    (0, "0"), (789, "789"), (999, "999"),
    (1_000, "1.0k"), (1_049, "1.0k"), (1_050, "1.1k"), (9_949, "9.9k"),
    (9_950, "10k"), (9_960, "10k"), (10_000, "10k"), (12_345, "12k"), (123_456, "123k"),
    (999_499, "999k"), (999_500, "1.0M"), (999_600, "1.0M"),
    (1_000_000, "1.0M"), (1_234_567, "1.2M"),
  ])
  func boundaries(n: Int, shown: String) {
    #expect(TurnUsage.count(n) == shown)
  }
}
