import AnalyzerTestKit
import Foundation
import Testing

@Suite(.serialized) struct ExitCodeContractTests {
    private static let spec = ExitCodeContractSpec(
        tool: "deadwood",
        findingSource: """
            private func unusedHelper() -> Int { 42 }
            @main struct Entry { static func main() {} }
            """,
        configurationForSeverity: { severity in
            #"{"rules": {"unused-function": {"severity": "\#(severity)"}}}"#
        },
        packageRoot: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    )

    @Test func `ADR-0018 exit code contract holds across severities, usage, unreadable corpus, config, and output`()
        throws
    {
        let failures = try Self.spec.verifyAll()
        #expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
    }
}
