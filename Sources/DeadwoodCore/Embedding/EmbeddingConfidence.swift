//  New in deadwood (experimental): the embedding-confidence signal wiring.
//  The math is lifted from SwiftStaticAnalysis's `swa anomaly` subcommand:
//  L2-normalize each candidate's embedding, then score it by 1 − (mean cosine
//  to its k nearest neighbours). A declaration whose snippet is a semantic
//  OUTLIER among the other unused candidates gets a high anomaly score — a
//  soft hint that it is more likely genuinely dead. It ONLY annotates the
//  finding note; it never changes which findings fire.

#if canImport(NaturalLanguage)
    import AemiKernel
    import Foundation
    import SemanticEmbedding

    // MARK: - EmbeddingConfidence

    struct EmbeddingConfidence: Sendable {
        /// k for the kNN outlier score.
        let neighbors: Int

        init(neighbors: Int = 5) {
            self.neighbors = neighbors
        }

        /// Anomaly score in `0...1` per snippet index (higher = more of an
        /// outlier). Empty when there are too few snippets or the provider
        /// fails — the caller then simply omits the annotation.
        func anomalyScores(
            snippets: [String],
            provider: any SemanticEmbeddingProvider
        ) async -> [Int: Double] {
            guard snippets.count > 1 else { return [:] }

            let vectors: [[Float]]
            do {
                vectors = try await provider.embed(snippets: snippets)
            } catch {
                return [:]
            }
            guard let dims = vectors.first?.count, dims > 0,
                vectors.allSatisfy({ $0.count == dims })
            else { return [:] }

            let count = vectors.count
            var flat = [Float]()
            flat.reserveCapacity(count * dims)
            for vec in vectors {
                flat.append(contentsOf: VectorMath.normalized(vec))
            }
            // One SIMD Gram matrix (4x4 NEON / AVX2+FMA / Apple AMX) replaces O(N^2) scalar dot products.
            let gram = VectorMath.gramMatrix(matrix: flat, rowCount: count, dimensions: dims)
            let k = min(neighbors, count - 1)

            var scores: [Int: Double] = [:]
            var sims = [Float]()
            sims.reserveCapacity(count - 1)
            for i in 0..<count {
                sims.removeAll(keepingCapacity: true)
                let row = i * count
                for j in 0..<count where i != j {
                    sims.append(gram[row + j])
                }
                sims.sort(by: >)
                let top = sims.prefix(k)
                guard !top.isEmpty else { continue }
                let mean = top.reduce(Float(0), +) / Float(top.count)
                scores[i] = Double(max(0, min(1, 1 - mean)))
            }
            return scores
        }
    }

    // MARK: - SearchMath

    /// Compatibility shim forwarding directly to `AemiKernel.VectorMath` (SIMD NEON / AVX2+FMA).
    enum SearchMath {
        static func l2Normalized(_ vector: [Float]) -> [Float] {
            VectorMath.normalized(vector)
        }

        static func cosine(_ lhs: [Float], _ rhs: [Float]) -> Float {
            guard !lhs.isEmpty, lhs.count == rhs.count else {
                let count = min(lhs.count, rhs.count)
                return count > 0 ? VectorMath.dot(Array(lhs.prefix(count)), Array(rhs.prefix(count))) : 0
            }
            return VectorMath.dot(lhs, rhs)
        }
    }
#endif
