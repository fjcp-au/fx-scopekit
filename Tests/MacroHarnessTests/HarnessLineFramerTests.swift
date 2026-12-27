import Foundation
import Testing

@testable import MacroHarness

/// The line framer and the reader loop behind the harness's stdout and stderr (115120,
/// 115727).
struct HarnessLineFramerTests {
  private func framed(_ chunks: [String]) -> (lines: [String], tail: String?) {
    var framer = HarnessLineFramer()
    let lines = chunks.flatMap { framer.append(Data($0.utf8)) }
    return (lines, framer.finish())
  }

  @Test func severalLinesInOneChunk() {
    #expect(framed(["a\nbb\nccc\n"]).lines == ["a", "bb", "ccc"])
  }

  @Test func emptyLinesAreKept() {
    #expect(framed(["\n\na\r\n\r\n"]).lines == ["", "", "a", ""])
  }

  @Test func aCarriageReturnEndingOneChunkIsDroppedWhenTheNewlineStartsTheNext() {
    #expect(framed(["abc\r", "\ndef\n"]).lines == ["abc", "def"])
  }

  @Test func aChunkWithNoNewlineThenOneWithSeveral() {
    #expect(framed(["ab", "c\nd", "e\nf"]).lines == ["abc", "de"])
    #expect(framed(["ab", "c\nd", "e\nf"]).tail == "f")
  }

  @Test func finishAfterAPartialScanGivesTheWholeTailOnce() {
    var framer = HarnessLineFramer()
    #expect(framer.append(Data("one\npar".utf8)) == ["one"])
    #expect(framer.append(Data("tial".utf8)) == [])
    #expect(framer.finish() == "partial")
    #expect(framer.finish() == nil)
    #expect(framer.append(Data("x\n".utf8)) == ["x"])
  }

  @Test func aCharacterSplitAcrossChunksSurvives() {
    var framer = HarnessLineFramer()
    let e = Array("é".utf8)
    #expect(framer.append(Data(Array("a".utf8) + [e[0]])) == [])
    #expect(framer.append(Data([e[1]] + Array("\n".utf8))) == ["aé"])
  }

  /// 115120: a long line fed in small chunks was rescanned from its start on every chunk.
  @Test func aLongLineIsScannedOnceHoweverSmallTheChunks() {
    var framer = HarnessLineFramer()
    let chunk = Data(repeating: UInt8(ascii: "x"), count: 1024)
    let chunks = 4096
    for _ in 0..<chunks { #expect(framer.append(chunk).isEmpty) }
    #expect(framer.append(Data("\n".utf8)).count == 1)
    #expect(framer.bytesScanned == chunks * 1024 + 1)
  }

  /// 115120: many lines in one chunk were each followed by a copy of the rest.
  @Test func eachByteIsScannedOnceAcrossManyLines() {
    var framer = HarnessLineFramer()
    let lines = (0..<20_000).map { "line \($0)\n" }
    let all = lines.joined()
    #expect(framer.append(Data(all.utf8)).count == 20_000)
    #expect(framer.bytesScanned == all.utf8.count)
  }

  #if os(macOS)
    /// 115727: an object autoreleased while a line is handled goes when the pass ends with
    /// the pool, and not until the reader's thread ends without it. The footprint is no
    /// test of this: its growth under load swung from 0 to 8 GB for one input size.
    @Test func theReaderDrainsAnAutoreleasePoolAfterEachPass() throws {
      #expect(try Self.releasedBeforeThePumpReturns(pooled: false) == 0)
      #expect(try Self.releasedBeforeThePumpReturns(pooled: true) == 50)
    }

    /// How many of the 50 objects autoreleased by the line callback are gone when `pump`
    /// returns on its own detached thread (whose pool drains only when it ends).
    private static func releasedBeforeThePumpReturns(pooled: Bool) throws -> Int {
      let pipe = Pipe()
      let released = Counter()
      let seen = Counter()
      let finished = DispatchSemaphore(value: 0)
      Thread.detachNewThread {
        HarnessProcess.pump(pipe.fileHandleForReading, pooled: pooled) { _ in
          _ = Unmanaged.passRetained(Probe(released)).autorelease()
        }
        seen.set(released.value)
        finished.signal()
      }
      let writer = pipe.fileHandleForWriting
      for _ in 0..<50 { try writer.write(contentsOf: Data("line\n".utf8)) }
      try writer.close()
      try #require(finished.wait(timeout: .now() + 60) == .success)
      return seen.value
    }

    private final class Counter: @unchecked Sendable {
      private let lock = NSLock()
      private var count = 0

      var value: Int { lock.withLock { count } }
      func increment() { lock.withLock { count += 1 } }
      func set(_ new: Int) { lock.withLock { count = new } }
    }

    private final class Probe {
      private let released: Counter
      init(_ released: Counter) { self.released = released }
      deinit { released.increment() }
    }
  #endif
}
