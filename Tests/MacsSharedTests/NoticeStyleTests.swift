@testable import MacsShared
import XCTest

// Warnings and errors red, routine notes untouched: by MICA's stated severity when there
// is one, else guessed from the text.
final class NoticeStyleTests: XCTestCase {
  func testLeadingWarningIsOne() {
    XCTAssertTrue(NoticeStyle.isWarning("warning: .git is writable"))
    XCTAssertTrue(NoticeStyle.isWarning("Warning: something's off"))
  }

  func testInlineWarningMentionIsOne() {
    XCTAssertTrue(NoticeStyle.isWarning("disk warning: almost full"))
  }

  func testRoutineNoticesAreNot() {
    XCTAssertFalse(NoticeStyle.isWarning("switched to conversation 075410"))
    XCTAssertFalse(NoticeStyle.isWarning("resumed conversation macs-dev"))
    XCTAssertFalse(NoticeStyle.isWarning("MICA ended."))
  }

  func testAStatedSeverityDecides() {
    XCTAssertTrue(NoticeStyle.isProblem("anything", severity: "warning"))
    XCTAssertTrue(NoticeStyle.isProblem("anything", severity: "error"))
    XCTAssertFalse(NoticeStyle.isProblem("warning: in the words only", severity: "info"))
    XCTAssertFalse(NoticeStyle.isProblem("[WARNING: x]", severity: "dire"), "unknown reads as info")
  }

  func testWithoutOneTheTextDecides() {
    XCTAssertTrue(NoticeStyle.isProblem("[WARNING: careful]", severity: nil))
    XCTAssertTrue(NoticeStyle.isProblem("[ERROR: unknown command '/nope']", severity: nil))
    XCTAssertTrue(NoticeStyle.isProblem("warning: .git is writable", severity: nil))
    XCTAssertFalse(NoticeStyle.isProblem("resumed conversation macs-dev", severity: nil))
  }

  func testAReplayedErrorIsAsRedAsAWarning() {
    XCTAssertTrue(NoticeStyle.isProblem("error: the harness refused the call", severity: nil))
    XCTAssertTrue(NoticeStyle.isProblem("Error: no such file", severity: nil))
    XCTAssertFalse(NoticeStyle.isProblem("errors cleared, resumed", severity: "info"))
  }
}
