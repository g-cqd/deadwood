//  deadwood's additions to analyzerkit's `SymbolFacts` declarations (roadmap 0055): the index and the top-level-code
//  nodes deadwood synthesizes.

import SymbolFacts

/// The facts' location types under the names deadwood's code has always used; SwiftSyntax declares a
/// `SourceLocation` too, and this module's name wins over it.
typealias SourceLocation = SymbolLocation
typealias SourceRange = SymbolRange

// MARK: - DeclarationIndex

/// Index of declarations for fast lookup.
///
/// Stores `Declaration` values once in `declarations` and keeps `Int32` index buckets by kind instead of duplicating
/// every `Declaration` struct.
struct DeclarationIndex: Sendable {
    /// All declarations (single backing store).
    private(set) var declarations: [Declaration] = []

    /// Declaration indices into `declarations` keyed by kind.
    private var indicesByKind: [DeclarationKind: [Int32]] = [:]

    init() {}

    /// Reserve backing capacity when total declaration count is known up front.
    mutating func reserveCapacity(_ count: Int) {
        declarations.reserveCapacity(count)
    }

    /// Add a declaration to the index.
    mutating func add(_ declaration: Declaration) {
        let index = Int32(declarations.count)
        declarations.append(declaration)
        indicesByKind[declaration.kind, default: []].append(index)
    }

    /// Find declarations of a specific kind.
    func find(kind: DeclarationKind) -> [Declaration] {
        guard let indices = indicesByKind[kind] else { return [] }
        return indices.map { declarations[Int($0)] }
    }
}

// MARK: - Top-level code

extension Declaration {
    /// Name of the node synthesized for a `#Preview` expansion.
    static let previewCodeName = "#Preview"

    /// Name of the node synthesized for file-scope statements.
    static let topLevelStatementsName = "top-level code"

    /// The name as findings show it: `fetch(id:)` for a function.
    var displayName: String {
        signature.map { name + $0.selectorString } ?? name
    }

    /// Whether this is the node synthesized for a `#Preview` expansion.
    var isPreviewCode: Bool {
        kind == .topLevelCode && name == Self.previewCodeName
    }
}
