import MacsSharedCore
import Testing

@Suite("CompactRows")
struct CompactRowsTests {
  /// A tiny tree: a container's children by name; a name not in it is a leaf.
  struct Tree {
    var children: [String: [String]]
    var collapsed: Set<String> = []
    /// What the view shows of each container; everything when absent.
    var shown: [String: [String]] = [:]

    func chain(_ first: String) -> [String] {
      CompactRows.chain(
        from: first,
        isExpanded: { !collapsed.contains($0) },
        shownChildren: { node in
          (shown[node] ?? children[node] ?? []).map { children[$0] == nil ? nil : $0 }
        },
        canJoin: { _, _ in true })
    }
  }

  @Test func aContainerWithOneChildSharesItsRow() {
    let tree = Tree(children: ["scopes": ["fx-isoscope"], "fx-isoscope": ["Session 1", "Session 2"]])
    #expect(tree.chain("scopes") == ["scopes", "fx-isoscope"])
  }

  @Test func aChainCompactsAllTheWayDown() {
    let tree = Tree(children: ["tools": ["sub"], "sub": ["fx-something"], "fx-something": ["a", "b"]])
    #expect(tree.chain("tools") == ["tools", "sub", "fx-something"])
  }

  @Test func itFollowsWhatTheViewShows() {
    var tree = Tree(children: [
      "scopes": ["fx-isoscope", "fx-macroscope", "fx-microscope"],
      "fx-isoscope": ["a"], "fx-macroscope": ["b"], "fx-microscope": ["c"],
    ])
    #expect(tree.chain("scopes") == ["scopes"], "three shown: no join")
    tree.shown["scopes"] = ["fx-macroscope"]
    #expect(tree.chain("scopes") == ["scopes", "fx-macroscope"], "one of three shown")
  }

  @Test func anEmptyFolderStaysAlone() {
    let tree = Tree(children: ["empty": []])
    #expect(tree.chain("empty") == ["empty"])
  }

  @Test func aLeafNeverJoins() {
    let tree = Tree(children: ["fx-isoscope": ["Session 1"]])
    #expect(tree.chain("fx-isoscope") == ["fx-isoscope"], "a session keeps its own row")
  }

  @Test func aCollapsedContainerEndsTheChain() {
    var tree = Tree(children: ["tools": ["sub"], "sub": ["fx-something"], "fx-something": ["a", "b"]])
    tree.collapsed = ["sub"]
    #expect(tree.chain("tools") == ["tools", "sub"])
    tree.collapsed = ["tools"]
    #expect(tree.chain("tools") == ["tools"])
  }

  @Test func canJoinCanRefuse() {
    let chain = CompactRows.chain(
      from: "fx-macroscope", isExpanded: { _ in true },
      shownChildren: { $0 == "fx-macroscope" ? ["Sources"] : [nil, nil] },
      canJoin: { parent, _ in parent != "fx-macroscope" })
    #expect(chain == ["fx-macroscope"])
  }

  @Test func theNames() {
    #expect(CompactRows.prefix(["scopes", "fx-isoscope"]) == "scopes / ")
    #expect(CompactRows.prefix(["tools", "sub", "x"]) == "tools / sub / ")
    #expect(CompactRows.prefix(["alone"]) == "")
    #expect(CompactRows.title(["scopes", "fx-isoscope"]) == "scopes / fx-isoscope")
  }
}
