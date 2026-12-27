import Foundation

/// What a remembered place belongs to (fx-agents-arch `2026-11-27-scroll-position-memory-design.md`):
/// the `scope` it is kept under (a microspace on the Mac, a pairing on the phone) and the
/// `item` in it (a conversation's id for a transcript, a path for a file).
public struct PlaceKey: Hashable, Sendable {
  public let scope: String
  public let item: String

  public init(scope: String, item: String) {
    self.scope = scope
    self.item = item
  }
}

/// A small bounded store of the places views were left at, so a view that is built again
/// opens where it was: written when a view goes away, read when it comes back.
///
/// - One store holds one kind of place (a `TranscriptPlace`, a `ViewerPlace`); the app
///   keeps one per kind.
/// - It keeps the `capacity` most recently used places and drops the least recently
///   used when a new one would pass it; reading a place counts as using it.
/// - It lives in memory, for the app's life: a relaunch starts afresh.
@MainActor
public final class PlaceMemory<Place: Sendable> {
  /// The most places kept.
  public let capacity: Int
  private var places: [PlaceKey: Place] = [:]
  /// Least recently used first.
  private var recency: [PlaceKey] = []

  /// - Parameter capacity: the most places kept; the design's is 200.
  public init(capacity: Int = 200) {
    self.capacity = max(1, capacity)
  }

  /// The places held now.
  public var count: Int { places.count }

  /// The held keys, the most recently used first.
  public var keysNewestFirst: [PlaceKey] { recency.reversed() }

  /// The place kept for `key`, if any; counts as a use.
  public func place(for key: PlaceKey) -> Place? {
    guard let place = places[key] else { return nil }
    touch(key)
    return place
  }

  /// Keeps `place` for `key`, the most recently used; drops the least recently used past
  /// the capacity. A nil `place` forgets the key.
  public func set(_ place: Place?, for key: PlaceKey) {
    guard let place else {
      remove(key)
      return
    }
    places[key] = place
    touch(key)
    while recency.count > capacity {
      places[recency.removeFirst()] = nil
    }
  }

  /// Forgets one place.
  public func remove(_ key: PlaceKey) {
    guard places.removeValue(forKey: key) != nil else { return }
    recency.removeAll { $0 == key }
  }

  /// Forgets every place kept under `scope` (a phone's pairing removed).
  public func removeAll(inScope scope: String) {
    recency.removeAll { $0.scope == scope }
    places = places.filter { $0.key.scope != scope }
  }

  private func touch(_ key: PlaceKey) {
    if let index = recency.lastIndex(of: key) { recency.remove(at: index) }
    recency.append(key)
  }
}

/// Where a file open in the web viewer was left: the page's scroll and its zoom.
public struct ViewerPlace: Hashable, Sendable {
  /// The zoom the viewer allows.
  public static let zoomRange: ClosedRange<Double> = 0.1...8

  public let x: Double
  public let y: Double
  public let zoom: Double

  /// A place with a scroll of at least zero and a zoom in `zoomRange`; a value that isn't
  /// a number falls to the page's start and natural size.
  public init(x: Double, y: Double, zoom: Double = 1) {
    self.x = x.isFinite ? max(0, x) : 0
    self.y = y.isFinite ? max(0, y) : 0
    self.zoom =
      zoom.isFinite ? min(max(zoom, Self.zoomRange.lowerBound), Self.zoomRange.upperBound) : 1
  }
}
