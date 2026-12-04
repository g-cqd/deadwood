public import ProjectModel
public import ReportSupport

/// The complete result of one analysis run.
public struct AnalysisReport: Sendable, Codable {
    public var findings: [Finding]
    /// Findings that matched a suppression directive; kept so suppression debt is visible.
    public var suppressed: [SuppressedFinding]
    /// Findings the engine produced that fell outside the configured
    /// ``ProjectModel/ReportScope``. Empty when no scope was set. Kept rather than dropped
    /// so a scoped run never looks like a clean one.
    public var outOfScope: [Finding] = []
    /// Files that failed to read, or whose analysis was cut short (a function
    /// over the dead-branch statement bound); either way the run is marked
    /// degraded, never silently complete. ``DegradedFile/skipped`` tells the
    /// two apart.
    public var degradedFiles: [DegradedFile]
    public var analyzedFileCount: Int
    /// Facts served from the incremental cache vs freshly parsed (0/0 when no
    /// cache was configured).
    public var cacheHits = 0
    public var cacheMisses = 0
    /// A single diagnostic for a cache that could not be read or decoded.
    public var cacheLoadFailure: String?

    /// Set when the run was cancelled before the corpus was complete.
    ///
    /// A whole-program analysis over a *partial* corpus does not merely report
    /// less — it reports wrongly, because "no reference anywhere" and "no clone
    /// elsewhere" are both conclusions drawn from the corpus being whole. A
    /// cancelled run therefore carries no findings at all, and callers must treat
    /// it as a failed run rather than a clean one.
    public var wasCancelled = false
    /// The whole-job limit the scan reached (``JobLimits``), if any: like a cancellation, the corpus is not whole. Not
    /// encoded; the CLI exits 75 without writing a report.
    public var limitReached: String? = nil
    /// Informational notes for stderr (e.g. the `--index-store` fallback
    /// message, or a one-line index summary). Never affects exit status.
    public var notes: [String] = []
    /// Set when the caller required an index store (`--identity index`) and none could be opened. Not encoded; the CLI
    /// exits 78 without writing a report.
    public var indexUnavailable: String? = nil
    /// Files classified by path conventions although a project encloses them. Not encoded; the envelope's run notes
    /// carry them.
    public var classificationIssues: [ClassificationIssue] = []
    /// Files the index store does not describe (no unit, or older than their unit): judged by name instead. Not encoded;
    /// the envelope lists them under `skippedFiles`, as arcleak does.
    public var uncoveredFiles: [SkippedFile] = []
    /// Seconds per phase, for `--timings`. Not encoded; the envelope carries them when asked.
    public var timings: [String: Double] = [:]

    /// The report's own keys, as before the shared surface (the envelope adds its own around them).
    private enum CodingKeys: String, CodingKey {
        case findings, suppressed, outOfScope, degradedFiles, analyzedFileCount, cacheHits, cacheMisses
        case cacheLoadFailure, wasCancelled, notes
    }

    public init(
        findings: [Finding] = [],
        suppressed: [SuppressedFinding] = [],
        degradedFiles: [DegradedFile] = [],
        analyzedFileCount: Int = 0
    ) {
        self.findings = findings
        self.suppressed = suppressed
        self.degradedFiles = degradedFiles
        self.analyzedFileCount = analyzedFileCount
    }

    public var maxSeverity: Severity? { findings.map(\.severity).max() }

    public struct SuppressedFinding: Sendable, Codable {
        public let finding: Finding
        /// The reason text from `-- reason`, if the author gave one.
        public let reason: String?

        public init(finding: Finding, reason: String?) {
            self.finding = finding
            self.reason = reason
        }
    }

    public struct DegradedFile: Sendable, Codable {
        public let path: String
        public let detail: String
        /// Whether the whole file went unanalyzed; false when only part of its
        /// analysis was skipped, such as one function over the statement bound.
        public let skipped: Bool

        public init(path: String, detail: String, skipped: Bool = true) {
            self.path = path
            self.detail = detail
            self.skipped = skipped
        }
    }
}

extension AnalysisReport {
    /// The report with every finding below `minimumConfidence` removed from ``findings`` and ``outOfScope``.
    ///
    /// A finding with no confidence is kept, since there is no level to compare. ``suppressed`` is left
    /// as it is, so suppression debt stays visible.
    /// - Returns: the filtered report, and how many findings were dropped from ``findings``.
    /// - Complexity: O(*n*) for *n* findings.
    package func keeping(minimumConfidence: Confidence) -> (report: AnalysisReport, dropped: Int) {
        func meetsMinimum(_ finding: Finding) -> Bool {
            finding.confidence.map { $0 >= minimumConfidence } ?? true
        }
        var copy = self
        copy.findings = findings.filter(meetsMinimum)
        copy.outOfScope = outOfScope.filter(meetsMinimum)
        return (copy, findings.count - copy.findings.count)
    }
}
