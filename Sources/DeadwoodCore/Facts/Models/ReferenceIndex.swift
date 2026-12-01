//  deadwood's index of analyzerkit's `SymbolFacts` references (roadmap 0055).

import SymbolFacts

// MARK: - ReferenceIndex

/// Index of references for fast lookup.
///
/// Stores `Reference` values once in `references` and keeps `Int32` index buckets in `byIdentifier` / `byFile`
/// instead of duplicating full `Reference` structs across three arrays (cuts peak RSS by ~25–30% on large corpora).
struct ReferenceIndex: Sendable {
    /// All references (single backing store).
    private(set) var references: [Reference] = []

    /// Reference indices into `references` keyed by identifier.
    private var indicesByIdentifier: [String: [Int32]] = [:]

    /// Reference indices into `references` keyed by file path.
    private var indicesByFile: [String: [Int32]] = [:]

    init() {}

    /// All unique referenced identifiers.
    var uniqueIdentifiers: Set<String> {
        Set(indicesByIdentifier.keys)
    }

    /// All files that contain at least one reference.
    var filesWithReferences: Dictionary<String, [Int32]>.Keys {
        indicesByFile.keys
    }

    /// Reserve backing capacity when total reference count is known up front.
    mutating func reserveCapacity(_ count: Int, fileCount: Int = 0) {
        references.reserveCapacity(count)
        if fileCount > 0 { indicesByFile.reserveCapacity(fileCount) }
    }

    /// Add a reference to the index.
    mutating func add(_ reference: Reference) {
        let index = Int32(references.count)
        references.append(reference)
        indicesByIdentifier[reference.identifier, default: []].append(index)
        indicesByFile[reference.location.file, default: []].append(index)
    }

    /// Find references to an identifier.
    func find(identifier: String) -> [Reference] {
        guard let indices = indicesByIdentifier[identifier] else { return [] }
        return indices.map { references[Int($0)] }
    }

    /// Find references in a specific file.
    func find(inFile file: String) -> [Reference] {
        guard let indices = indicesByFile[file] else { return [] }
        return indices.map { references[Int($0)] }
    }

    /// Reference indices into `references` for `file` without copying `Reference` structs.
    func indices(inFile file: String) -> [Int32] {
        indicesByFile[file] ?? []
    }
}
