# Research register

Every paper deadwood's sources and documents cite, and the ones the family's research proposed for dead-code
analysis: what became of each, and the evidence. `swift-ci research` checks this file (every citation needs an entry,
every entry the evidence its status needs, and each path and quoted text must exist; `repo:path` is another
repository of the family).

An **applied** entry names the code, a test against an independent oracle, a challenge (a bug planted in the code that
the test catches, with what it reported), a benchmark, and the production caller. **Rejected** gives the reason and
the measurement behind it; **not-applicable** why the problem does not arise; **open** what is missing.

## Reachability

### Beamer, Asanović & Patterson 2012, Direction-Optimizing Breadth-First Search

- status: applied
- applied: `Sources/DeadwoodCore/Engine/Reachability/ParallelBFS.swift` "Beamer"
- test: `Tests/DeadwoodCoreTests/ParallelBFSTests.swift` "Random graphs reach what plain BFS reaches, in every switching regime"
- challenge: `Tests/DeadwoodCoreTests/ParallelBFSTests.swift` "in every switching regime": a bottom-up step that reads only a node's first predecessor fails it with 142 issues; the 34 other BFS tests all passed with that bug.
- benchmark: `Benchmarks/Benchmarks/DeadwoodBenchmarks/DeadwoodBenchmarks.swift` "direction-optimizing parallel"
- leveraged: `Sources/DeadwoodCore/Engine/Reachability/ReachabilityGraph.swift` "ParallelBFS"
- recommends: 500,000 nodes of degree 8 from 16 roots: 19 ms p50 against 45 ms for the sequential BFS (2.4×). The graph-algorithm audit's O(V)-per-level scan is gone: the switching counters are updated per level from the frontier (`Sources/DeadwoodCore/Engine/Reachability/ParallelBFS.swift` "Incremental Beamer counters"). The graph is `Int32` CSR (`Sources/DeadwoodCore/Engine/Reachability/DenseGraph.swift` "flat Int32 arrays"), as the bleeding-edge report described it.

### Then, Kaufmann, Chirigati, Hoang-Vu, Pham, Kemper, Neumann & Vo 2014, The More the Merrier: Efficient Multi-Source Graph Traversal (MS-BFS)

- status: rejected
- reason: proposed by the bleeding-edge report for many-root reachability. deadwood asks one question per run (what all roots reach together), which is one BFS from the set of roots, not 64 searches to batch; the whole graph build and BFS of 200 files takes 45 ms.
- benchmark: `Benchmarks/Benchmarks/DeadwoodBenchmarks/DeadwoodBenchmarks.swift` "graph build + BFS 200 files"

### Chambi, Lemire, Kaser & Godin 2016, Better Bitmap Performance with Roaring Bitmaps

- status: rejected
- reason: proposed for sparse node sets. deadwood's visited set is dense (most declarations of a corpus are reached), where a flat bitmap is smaller and faster than Roaring's containers; the 500,000-node BFS runs in 19 ms with it.
- benchmark: `Benchmarks/Benchmarks/DeadwoodBenchmarks/DeadwoodBenchmarks.swift` "direction-optimizing parallel"

## Call resolution

### Dean, Grove & Chambers 1995, Optimization of Object-Oriented Programs Using Static Class Hierarchy Analysis (CHA)

- status: applied
- applied: `Sources/DeadwoodCore/Engine/Reachability/DependencyExtractor.swift` "computeProtocolEdges"
- test: `Tests/DeadwoodCoreTests/HierarchyDifferentialTests.swift` "Through a used protocol, the members witnessing its requirements stay alive and only those"
- challenge: `Tests/DeadwoodCoreTests/HierarchyDifferentialTests.swift` "Through a used protocol": treating every same-named member as a witness, whatever its type conforms to, fails it; so do conformances not followed through refinements and superclasses, and conformances an extension adds being dropped (8 issues each, with the conformance-closure test).
- benchmark: `Benchmarks/Benchmarks/DeadwoodBenchmarks/DeadwoodBenchmarks.swift` "graph build + BFS 200 files"
- leveraged: `Sources/DeadwoodCore/Engine/Reachability/DependencyExtractor.swift` "witnessEdges = computeProtocolEdges("
- recommends: on Swift protocols: a requirement reaches the member of that name in every type whose conformances, through refined protocols, superclasses and extensions, include the protocol. The test checks it on 150 random hierarchies (up to 6 protocols, 8 types) through `Analyzer.analyze(files:)`, with the conformance closure on 300 more. References to members are resolved by name; the index-store mode resolves them with the compiler's USRs instead.

### Bacon & Sweeney 1996, Fast Static Analysis of C++ Virtual Function Calls (RTA)

- status: rejected
- reason: RTA keeps a witness only if its type is instantiated somewhere reachable. deadwood already drops the witnesses of a conforming type nothing names, with the type itself; what RTA would add is a type named but never instantiated. In Swift, instantiation is not visible in syntax: `.init()` and static factories through an inferred type, `Decodable` types built from a metatype, generic `T()`, literals through `ExpressibleBy…`. Syntax-only RTA would report types that are created, a false positive deadwood must not make. The index-store mode resolves references with the compiler's USRs.
- test: `Tests/DeadwoodCoreTests/HierarchyDifferentialTests.swift` "A conforming type nothing names is reported with its witnesses, though its protocol is used"

## Dead branches

### Wegman & Zadeck 1991, Constant Propagation with Conditional Branches (SCCP)

- status: applied
- applied: `Sources/DeadwoodCore/Engine/DataFlow/SCCPAnalysis.swift` "Wegman & Zadeck 1991"
- test: `Tests/DeadwoodCoreTests/SCCPDifferentialTests.swift` "A branch SCCP calls dead is one no input takes, with shadowing, parameters and mutation"
- challenge: `Tests/DeadwoodCoreTests/SCCPDifferentialTests.swift` "with shadowing, parameters and mutation": the released 0.17.3 fails it (it reported branches that run: names shadowed or shared with parameters, `var`s changed by `toggle()`), as do a meet keeping the first of two constants, a constant condition enabling both edges, and method calls on a `var` not counted as writes (4 issues).
- benchmark: `Benchmarks/Benchmarks/DeadwoodBenchmarks/DeadwoodBenchmarks.swift` "dead-branch stage 200 files"
- leveraged: `Sources/DeadwoodCore/Engine/DataFlow/DeadBranchPass.swift` "SCCPAnalysis()"
- recommends: the test runs a concrete interpreter on 2,400 random loop-free functions for 20 inputs each; a second test checks precision (every untaken branch of a constant-only function reported; 0.17.3 missed 181). The fix in 0.17.4 (names trusted only with one local declaration, assignments and parentheses folded, overflow folded to no constant) costs 80 ms against 73 ms p50 for the stage over 200 files.

### Braun, Buchwald, Hack, Leißa, Mallon & Zwinkau 2013, Simple and Efficient Construction of Static Single Assignment Form

- status: rejected
- reason: proposed by the bleeding-edge report to replace deadwood's CFG and data-flow passes with SSA built in analyzerkit and shared with arcleak and fcheck. Here, SSA would give each declaration of a shadowed name its own value, which SCCP now gives up on (0.17.4). Nothing measured calls for that: over the 44 packages checked out as the family's dependencies and the family's own sources, `dead-branch` reports nothing, either before or after 0.17.4 dropped shadowed names. On single-declaration programs the precision test finds every untaken branch. The shared-IR half is in analyzerkit's own register.
- test: `Tests/DeadwoodCoreTests/SCCPDifferentialTests.swift` "Where every name is one constant, every branch no run takes is called dead"
