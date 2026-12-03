//  Benchmark-only stage entry points for the local `Benchmarks/` package.
//  Hidden behind `@_spi(Benchmarks)`: not supported public API, exists so the
//  benchmark harness can time individual pipeline stages (extraction, graph
//  build + BFS, dead branches) without duplicating pipeline internals.

public import CorpusScan
import SwiftParser
import SwiftSyntax

// MARK: - BenchmarkFacts

/// Opaque aggregated corpus facts, prepared once in benchmark setup so the
/// graph stage measures graph build + BFS only.
@_spi(Benchmarks)
public struct BenchmarkFacts: Sendable {
    let result: AnalysisResult
    let context: CorpusContext
}

/// A generated graph for the reachability benchmarks, built once in setup.
@_spi(Benchmarks)
public struct BenchmarkGraph: Sendable {
    let graph: DenseGraph

    /// `nodes` nodes, each referencing `degree` others at random (seeded), and `roots` roots: a large connected
    /// component with a long frontier, where direction-optimizing BFS (Beamer, Asanović & Patterson 2012) switches to
    /// bottom-up.
    public init(nodes: Int, degree: Int, roots: Int, seed: UInt64) {
        var state = seed
        func next() -> Int32 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int32(truncatingIfNeeded: (state >> 33) % UInt64(nodes))
        }
        var edges: [(from: Int32, to: Int32)] = []
        edges.reserveCapacity(nodes * degree)
        for u in 0..<nodes {
            for _ in 0..<degree { edges.append((Int32(u), next())) }
        }
        graph = DenseGraph(nodeCount: nodes, edges: edges, roots: Set((0..<roots).map { _ in next() }))
    }
}

// MARK: - BenchmarkStages

/// Per-stage entry points mirroring what the Analyzer pipeline runs per file.
/// Every function returns an opaque count so callers can black-hole a value
/// derived from the full computation.
@_spi(Benchmarks)
public enum BenchmarkStages {
    /// Extraction stage: parse + fold + collect declaration/reference/scope
    /// facts for every source.
    public static func extractFacts(sources: [(path: String, source: String)]) -> Int {
        var total = 0
        for entry in sources {
            let facts = StaticAnalyzer().collectFacts(source: entry.source, file: entry.path)
            total += facts.declarations.count + facts.references.count
        }
        return total
    }

    /// Aggregate corpus facts (benchmark setup for the graph stage; not the
    /// timed region).
    public static func prepareFacts(sources: [(path: String, source: String)]) -> BenchmarkFacts {
        let perFile = sources.map { entry in
            StaticAnalyzer().collectFacts(source: entry.source, file: entry.path)
        }
        let result = StaticAnalyzer.aggregate(perFile, files: sources.map(\.path))
        return BenchmarkFacts(result: result, context: CorpusContext(result: result))
    }

    /// The facts cache at `root` for the run over `workspace`, for the warm benchmark.
    public static func cache(root: String, workspace: String) -> CacheLocation {
        CacheLocation(root: root, workspace: workspace)
    }

    /// Reachability alone: direction-optimizing parallel BFS, or the sequential BFS it replaces.
    public static func reachable(_ graph: BenchmarkGraph, parallel: Bool) async -> Int {
        parallel
            ? await ParallelBFS.computeReachable(graph: graph.graph).count
            : graph.graph.computeReachableSequential().count
    }

    /// Graph stage: root detection + dependency edges + reachability BFS.
    public static func graphAndReachability(_ facts: BenchmarkFacts) async -> Int {
        let extractor = DependencyExtractor()
        let graph = await extractor.buildGraph(from: facts.result, context: facts.context)
        return await graph.computeUnreachable().count
    }

    /// Dead-branch stage: parse + CFG construction + SCCP over every
    /// function body of every source.
    public static func deadBranchStage(sources: [(path: String, source: String)]) -> Int {
        var total = 0
        for entry in sources {
            let tree = foldedTree(Parser.parse(source: entry.source))
            let converter = SourceLocationConverter(fileName: entry.path, tree: tree)
            total +=
                DeadBranchPass.run(tree: tree, file: entry.path, converter: converter)
                .findings.count
        }
        return total
    }
}
