internal import ControlFlow

//  CSR (Compressed Sparse Row) dense graph representation for parallel and sequential BFS:
//  4 flat Int32 arrays total (`forwardOffsets`, `forwardEdges`, `reverseOffsets`, `reverseEdges`)
//  instead of `2 * V` heap-allocated `[Int]` arrays (cuts graph memory by ~4x and eliminates
//  pointer chasing on every BFS hop).

// MARK: - DenseGraph

/// Dense CSR graph representation optimized for direction-optimizing BFS.
///
/// Node identity is the declaration's corpus index (`0..<nodeCount`): integer indices map directly
/// to CSR offset slots and bitmap positions with zero hashing or per-node heap buffers.
struct DenseGraph: Sendable {
    /// Number of vertices in the graph.
    let nodeCount: Int

    /// Forward CSR offsets (`nodeCount + 1` elements); outgoing edges of `u` live at
    /// `forwardEdges[Int(forwardOffsets[u])..<Int(forwardOffsets[u + 1])]`.
    let forwardOffsets: [Int32]
    let forwardEdges: [Int32]

    /// Reverse CSR offsets (`nodeCount + 1` elements) for bottom-up BFS.
    let reverseOffsets: [Int32]
    let reverseEdges: [Int32]

    /// Root node indices.
    let roots: [Int]

    /// Total number of directed edges.
    let edgeCount: Int

    /// Snapshot an adjacency structure (the reachability actor's state) into compact `Int32` CSR.
    init(adjacency source: ContiguousArray<[Int32]>, roots rootIndices: Set<Int32>) {
        let count = source.count
        var fwdOffsets = [Int32](repeating: 0, count: count + 1)
        var inDegrees = [Int32](repeating: 0, count: count)
        var total = 0

        for u in 0..<count {
            let targets = source[u]
            total += targets.count
            fwdOffsets[u + 1] = Int32(total)
            for target in targets {
                inDegrees[Int(target)] += 1
            }
        }

        var fwdEdges = [Int32]()
        fwdEdges.reserveCapacity(total)
        for u in 0..<count {
            fwdEdges.append(contentsOf: source[u])
        }

        var revOffsets = [Int32](repeating: 0, count: count + 1)
        var running: Int32 = 0
        for v in 0..<count {
            revOffsets[v] = running
            running += inDegrees[v]
        }
        revOffsets[count] = running

        var revCursor = revOffsets
        var revEdges = [Int32](repeating: 0, count: total)
        for u in 0..<count {
            let u32 = Int32(u)
            for target in source[u] {
                let dst = Int(target)
                let pos = Int(revCursor[dst])
                revEdges[pos] = u32
                revCursor[dst] = Int32(pos + 1)
            }
        }

        self.nodeCount = count
        self.forwardOffsets = fwdOffsets
        self.forwardEdges = fwdEdges
        self.reverseOffsets = revOffsets
        self.reverseEdges = revEdges
        self.edgeCount = total
        self.roots = rootIndices.compactMap { index in
            let value = Int(index)
            return value >= 0 && value < count ? value : nil
        }
    }

    /// Build from an explicit edge list (test convenience). Out-of-range endpoints are skipped defensively.
    init(nodeCount: Int, edges: [(from: Int32, to: Int32)], roots rootIndices: Set<Int32>) {
        var source = ContiguousArray<[Int32]>(repeating: [], count: nodeCount)
        for edge in edges {
            guard edge.from >= 0, Int(edge.from) < nodeCount,
                edge.to >= 0, Int(edge.to) < nodeCount
            else { continue }
            source[Int(edge.from)].append(edge.to)
        }
        self.init(adjacency: source, roots: rootIndices)
    }

    /// Whether the graph is empty.
    var isEmpty: Bool { nodeCount == 0 }

    /// Out-degree of `node` in O(1).
    @inline(__always)
    func outDegree(of node: Int) -> Int {
        Int(forwardOffsets[node + 1] - forwardOffsets[node])
    }

    /// Contiguous slice of outgoing neighbors of `node` (zero allocation).
    @inline(__always)
    func neighbors(of node: Int) -> ArraySlice<Int32> {
        forwardEdges[Int(forwardOffsets[node])..<Int(forwardOffsets[node + 1])]
    }

    /// Contiguous slice of incoming predecessors of `node` (zero allocation).
    @inline(__always)
    func predecessors(of node: Int) -> ArraySlice<Int32> {
        reverseEdges[Int(reverseOffsets[node])..<Int(reverseOffsets[node + 1])]
    }

    /// Compatibility views for unit tests inspecting adjacency lists directly.
    var adjacency: [[Int]] {
        (0..<nodeCount).map { neighbors(of: $0).map(Int.init) }
    }

    var reverseAdjacency: [[Int]] {
        (0..<nodeCount).map { predecessors(of: $0).map(Int.init) }
    }

    /// Total edges out of a set of nodes (direction-optimizing heuristic, O(|nodes|)).
    func totalOutEdges(from nodes: [Int]) -> Int {
        nodes.reduce(0) { $0 + outDegree(of: $1) }
    }
}

// MARK: - DenseGraph + Sequential BFS

extension DenseGraph {
    /// Sequential BFS reference implementation (also the small-graph fast path for `ParallelBFS`).
    func computeReachableSequential() -> Set<Int> {
        computeReachableSequential(from: roots)
    }

    /// Sequential BFS from an explicit root set. Out-of-range roots are skipped defensively.
    func computeReachableSequential(from rootSet: [Int]) -> Set<Int> {
        guard !rootSet.isEmpty else { return [] }

        var visited = [Bool](repeating: false, count: nodeCount)
        var queue = ArrayQueue<Int>()
        queue.reserveCapacity(nodeCount)

        for root in rootSet where root >= 0 && root < nodeCount && !visited[root] {
            visited[root] = true
            queue.append(root)
        }

        while let current = queue.popFirst() {
            for target in neighbors(of: current) {
                let neighbor = Int(target)
                if !visited[neighbor] {
                    visited[neighbor] = true
                    queue.append(neighbor)
                }
            }
        }

        var result = Set<Int>()
        for index in 0..<nodeCount where visited[index] {
            result.insert(index)
        }
        return result
    }
}
