import Testing

@testable import MacsSharedCore

/// The subdirectories shown under a microspace while sessions work in them.
struct WorkdirTreeTests {
  /// A tree as `name[children]`, for readable expectations.
  private func shape(_ nodes: [WorkdirTree.Node]) -> String {
    nodes.map { node in
      node.children.isEmpty ? node.name : node.name + "[" + shape(node.children) + "]"
    }.joined(separator: " ")
  }

  @Test func theRootAndUnknownAddNoNode() {
    #expect(WorkdirTree.nodes(workdirs: [nil, ".", "", "/abs", "../out"]).isEmpty)
    #expect(WorkdirTree.key(nil) == nil)
    #expect(WorkdirTree.key(".") == nil)
    #expect(WorkdirTree.key("/abs") == nil)
  }

  @Test func aSessionsDirectoryComesWithTheOnesOnTheWay() {
    let nodes = WorkdirTree.nodes(workdirs: ["docs/api/v2"])
    #expect(shape(nodes) == "docs[api[v2]]")
    #expect(WorkdirTree.paths(nodes) == ["docs", "docs/api", "docs/api/v2"])
  }

  @Test func sharedAndDuplicateDirectoriesAreOneNodeInNameOrder() {
    let nodes = WorkdirTree.nodes(workdirs: ["src/b", "docs", "src/a", "docs", nil, "Zed"])
    #expect(shape(nodes) == "Zed docs src[a b]", "code-point order, as the walk")
  }

  @Test func aSessionIsPlacedByItsDirectoryInTheForm() {
    #expect(WorkdirTree.key("docs/") == "docs")
    #expect(WorkdirTree.key("./docs/../src") == "src")
    #expect(WorkdirTree.nodes(workdirs: ["docs/"]).map(\.path) == ["docs"])
  }
}
