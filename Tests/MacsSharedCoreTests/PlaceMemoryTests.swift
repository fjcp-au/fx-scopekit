import MacsSharedCore
import Testing

/// The bounded store of the places views were left at, and the web viewer's place.
@MainActor
@Suite struct PlaceMemoryTests {
  private func key(_ item: String, scope: String = "mac") -> PlaceKey {
    PlaceKey(scope: scope, item: item)
  }

  @Test func aPlaceComesBackForItsKey() {
    let memory = PlaceMemory<Int>()
    memory.set(7, for: key("a"))
    #expect(memory.place(for: key("a")) == 7)
    #expect(memory.place(for: key("b")) == nil)
    #expect(memory.place(for: key("a", scope: "phone")) == nil, "the scope is part of the key")
  }

  @Test func settingAgainReplacesIt() {
    let memory = PlaceMemory<Int>()
    memory.set(1, for: key("a"))
    memory.set(2, for: key("a"))
    #expect(memory.place(for: key("a")) == 2)
    #expect(memory.count == 1)
  }

  @Test func theDefaultKeepsTheMostRecentTwoHundred() {
    let memory = PlaceMemory<Int>()
    #expect(memory.capacity == 200)
    for index in 0..<250 { memory.set(index, for: key("\(index)")) }
    #expect(memory.count == 200)
    #expect(memory.place(for: key("49")) == nil, "the oldest fifty went")
    #expect(memory.place(for: key("50")) == 50)
    #expect(memory.place(for: key("249")) == 249)
  }

  @Test func theLeastRecentlyUsedGoesFirstAndReadingCountsAsUse() {
    let memory = PlaceMemory<Int>(capacity: 3)
    memory.set(1, for: key("a"))
    memory.set(2, for: key("b"))
    memory.set(3, for: key("c"))
    #expect(memory.place(for: key("a")) == 1, "a is used again")
    memory.set(4, for: key("d"))
    #expect(memory.place(for: key("b")) == nil, "b was the least recently used")
    #expect(memory.keysNewestFirst == [key("d"), key("a"), key("c")])
  }

  @Test func settingNilForgetsTheKey() {
    let memory = PlaceMemory<Int>(capacity: 3)
    memory.set(1, for: key("a"))
    memory.set(nil, for: key("a"))
    #expect(memory.count == 0)
    memory.set(nil, for: key("never-set"))
    #expect(memory.count == 0)
  }

  @Test func removingAScopeForgetsOnlyItsPlaces() {
    let memory = PlaceMemory<Int>()
    memory.set(1, for: key("a", scope: "pairing-1"))
    memory.set(2, for: key("b", scope: "pairing-1"))
    memory.set(3, for: key("a", scope: "pairing-2"))
    memory.removeAll(inScope: "pairing-1")
    #expect(memory.count == 1)
    #expect(memory.place(for: key("a", scope: "pairing-2")) == 3)
    #expect(memory.keysNewestFirst == [key("a", scope: "pairing-2")])
  }

  @Test func aCapacityBelowOneKeepsOne() {
    let memory = PlaceMemory<Int>(capacity: 0)
    memory.set(1, for: key("a"))
    memory.set(2, for: key("b"))
    #expect(memory.count == 1)
    #expect(memory.place(for: key("b")) == 2)
  }

  // MARK: The web viewer's place

  @Test func aViewerPlaceKeepsAScrollAndAZoom() {
    let place = ViewerPlace(x: 12, y: 340.5, zoom: 2)
    #expect(place.x == 12)
    #expect(place.y == 340.5)
    #expect(place.zoom == 2)
    #expect(ViewerPlace(x: 0, y: 0).zoom == 1, "the natural size by default")
  }

  @Test func aViewerPlaceIsClamped() {
    let low = ViewerPlace(x: -5, y: -1, zoom: 0.001)
    #expect(low.x == 0)
    #expect(low.y == 0)
    #expect(low.zoom == ViewerPlace.zoomRange.lowerBound)
    #expect(ViewerPlace(x: 0, y: 0, zoom: 99).zoom == ViewerPlace.zoomRange.upperBound)
  }

  @Test func aViewerPlaceThatIsNotANumberFallsToTheStart() {
    let place = ViewerPlace(x: .nan, y: .infinity, zoom: .nan)
    #expect(place.x == 0)
    #expect(place.y == 0)
    #expect(place.zoom == 1)
  }

  @Test func theMemoryHoldsViewerPlacesByPath() {
    let memory = PlaceMemory<ViewerPlace>()
    let key = PlaceKey(scope: "/Users/me/space", item: "docs/design.svg")
    memory.set(ViewerPlace(x: 3, y: 4, zoom: 1.5), for: key)
    #expect(memory.place(for: key) == ViewerPlace(x: 3, y: 4, zoom: 1.5))
  }
}
