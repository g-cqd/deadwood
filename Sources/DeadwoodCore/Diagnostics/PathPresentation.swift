public import ReportSupport
internal import SourceCorpus

extension Finding: PathPresentableFinding {
    public func relativized(using presenter: PathPresenter) -> Finding {
        Finding(
            rule: rule,
            severity: severity,
            path: presenter.path(path),
            line: line,
            column: column,
            message: presenter.text(message),
            note: note.map(presenter.text),
            confidence: confidence,
            fingerprintPath: presenter.updatedFingerprintPath(from: path, preserving: fingerprintPath)
        )
    }

    public func fingerprintAnchored(to root: String) -> Finding {
        Finding(
            rule: rule,
            severity: severity,
            path: path,
            line: line,
            column: column,
            message: message,
            note: note,
            confidence: confidence,
            fingerprintPath: RepositoryRoot.relativize(path, to: root)
        )
    }
}

extension AnalysisReport.SuppressedFinding: SuppressedFindingContainer {}

extension AnalysisReport.DegradedFile: PathPresentableDegradedFile {
    public func relativized(using presenter: PathPresenter) -> AnalysisReport.DegradedFile {
        AnalysisReport.DegradedFile(path: presenter.path(path), detail: presenter.text(detail), skipped: skipped)
    }
}

extension AnalysisReport: PathPresentableReport {}
