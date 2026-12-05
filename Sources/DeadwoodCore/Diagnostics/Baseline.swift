public import ReportSupport

public typealias Baseline = FindingBaseline<Finding>

extension Finding: Fingerprinted {}

extension FindingBaseline where Finding == DeadwoodCore.Finding {
    public static func load(path: String) throws(DeadwoodError) -> Self {
        try load(path: path, as: DeadwoodError.self)
    }

    public func write(path: String) throws(DeadwoodError) {
        try write(path: path, tool: ToolInfo.name, as: DeadwoodError.self)
    }
}

extension Finding {
    public var fingerprint: String {
        Fingerprint.make(
            rule: rule.rawValue,
            path: fingerprintPath ?? path,
            line: line,
            column: column,
            message: message
        )
    }
}
