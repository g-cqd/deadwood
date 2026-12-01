internal import ControlFlow
import ProjectModel
import SwiftParser
import SwiftSyntax
import SymbolFacts

//  Lifted from SwiftStaticAnalysis (MIT) — SwiftStaticAnalysisCore.swift.
//  Changes during the lift:
//  - The `@_exported import SwiftSyntax` re-export is gone; SwiftSyntax is
//    an implementation detail of this module.
//  - `SwiftFileParser` (actor + LRU cache) is replaced by direct
//    `Parser.parse(source:)`; file reading happens in the Analyzer through
//    `BoundedFileReader`, so parsing here is pure and synchronous.
//  - `AnalysisStatistics` bookkeeping dropped.

// MARK: - StaticAnalyzer

/// Collects declaration/reference/scope facts from Swift sources: the
/// shared substrate every detection pass consumes.
struct StaticAnalyzer: Sendable {
    /// Concurrency limits for the corpus fan-out.
    let concurrency: ConcurrencyConfiguration

    init(concurrency: ConcurrencyConfiguration = .default) {
        self.concurrency = concurrency
    }

    /// Collect facts from one file's already-parsed tree. The caller
    /// provides the file's one `SourceLocationConverter`; both collectors
    /// share it instead of rebuilding the line table.
    func collectFacts(
        tree: SourceFileSyntax,
        file: String,
        converter: SourceLocationConverter
    ) -> FileAnalysisResult {
        // analyzerkit's collectors (roadmap 0055); deadwood does not report macro declarations, so it does not read them.
        let symbols = FileSymbolFacts.collect(tree: tree, file: file, converter: converter)
        let content = ProjectClassification.contentRegion(path: file, tree: tree)

        return FileAnalysisResult(
            file: file,
            declarations: symbols.declarations.filter { $0.kind != .macro } + symbols.imports
                + Self.topLevelCodeDeclarations(tree: tree, file: file, converter: converter),
            references: symbols.references,
            scopes: symbols.scopes,
            stringLiteralTokens: symbols.stringLiteralTokens,
            commentTokens: symbols.commentTokens,
            isGenerated: content.contains(.generated),
            isTestCode: content.contains(.test),
            contentRegion: content.rawValue,
            regionSpans: CodeRegionScanner.scan(tree, converter: converter).map(CodeRegionSpan.init)
        )
    }

    /// One synthesized node per run of file-scope code (`#Preview`, script
    /// statements). Their line ranges hold the references made from that
    /// code, so reachability sees them; `RootDetector` roots them.
    static func topLevelCodeDeclarations(
        tree: SourceFileSyntax,
        file: String,
        converter: SourceLocationConverter
    ) -> [Declaration] {
        TopLevelCodeScanner.scan(tree, converter: converter).map { code in
            let start = SourceLocation(file: file, line: code.startLine, column: 1)
            let end = SourceLocation(file: file, line: code.endLine, column: 1)
            return Declaration(
                name: Self.topLevelCodeName(for: code),
                kind: .topLevelCode,
                accessLevel: .private,
                modifiers: [],
                location: start,
                range: SourceRange(start: start, end: end),
                scope: .global
            )
        }
    }

    private static func topLevelCodeName(for code: TopLevelCode) -> String {
        switch code.kind {
        case .preview: Declaration.previewCodeName
        case .macro: "#\(code.macroName)"
        case .statements: Declaration.topLevelStatementsName
        }
    }

    /// Collect facts from one source string (parses and folds it first).
    func collectFacts(source: String, file: String) -> FileAnalysisResult {
        let tree = foldedTree(Parser.parse(source: source))
        let converter = SourceLocationConverter(fileName: file, tree: tree)
        return collectFacts(tree: tree, file: file, converter: converter)
    }

    /// Parse and collect facts for a corpus of in-memory sources in
    /// parallel, then aggregate deterministically (input order).
    func analyze(sources: [(path: String, source: String)]) async -> AnalysisResult {
        let results = await ParallelProcessor.map(
            sources,
            maxConcurrency: concurrency.maxConcurrentFiles
        ) { entry in
            self.collectFacts(source: entry.source, file: entry.path)
        }
        return Self.aggregate(results, files: sources.map(\.path))
    }

    /// Merge per-file facts into one corpus-wide result.
    static func aggregate(_ results: [FileAnalysisResult], files: [String]) -> AnalysisResult {
        var builder = AnalysisResultBuilder(
            declarationCapacity: results.reduce(0) { $0 + $1.declarations.count },
            referenceCapacity: results.reduce(0) { $0 + $1.references.count },
            fileCount: results.count
        )
        for result in results {
            builder.append(result, isGenerated: result.isGenerated, isTestCode: result.isTestCode)
        }
        return builder.build(files: files)
    }
}

/// Incremental builder for ``AnalysisResult`` so streaming callers can fold per-file facts without copying them into
/// an intermediate `[FileAnalysisResult]` array.
struct AnalysisResultBuilder {
    private var declarationIndex = DeclarationIndex()
    private var referenceIndex = ReferenceIndex()
    private var scopeTree = ScopeTree()
    private var stringOccurrences: [String: [SourceLocation]] = [:]
    private var commentTokens: Set<String> = []
    private var generatedFiles: Set<String> = []
    private var testFiles: Set<String> = []
    private var regionSpansByFile: [String: [CodeRegionSpan]] = [:]

    init(declarationCapacity: Int, referenceCapacity: Int, fileCount: Int) {
        declarationIndex.reserveCapacity(declarationCapacity)
        referenceIndex.reserveCapacity(referenceCapacity, fileCount: fileCount)
    }

    mutating func append(_ facts: FileAnalysisResult, isGenerated: Bool, isTestCode: Bool) {
        for declaration in facts.declarations {
            declarationIndex.add(declaration)
        }
        for reference in facts.references {
            referenceIndex.add(reference)
        }
        for scope in facts.scopes {
            scopeTree.add(scope)
        }
        commentTokens.formUnion(facts.commentTokens)
        if isTestCode { testFiles.insert(facts.file) }
        if isGenerated {
            generatedFiles.insert(facts.file)
        } else {
            for occurrence in facts.stringLiteralTokens {
                stringOccurrences[occurrence.token, default: []].append(
                    SourceLocation(file: facts.file, line: occurrence.line, column: 1)
                )
            }
        }
        if !facts.regionSpans.isEmpty {
            regionSpansByFile[facts.file] = facts.regionSpans
        }
    }

    func build(files: [String]) -> AnalysisResult {
        AnalysisResult(
            files: files,
            declarations: declarationIndex,
            references: referenceIndex,
            scopes: scopeTree,
            stringLiteralOccurrences: stringOccurrences,
            commentTokens: commentTokens,
            generatedFiles: generatedFiles,
            testFiles: testFiles,
            regionSpansByFile: regionSpansByFile
        )
    }
}
