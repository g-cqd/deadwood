import DeadwoodCore
import Foundation
import Testing

@Suite struct IdentityOptionTests {
    @Test func `required index store reports unavailable instead of falling back to syntax`() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("deadwood-identity-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Sample.swift").path
        try "private func unusedHelper() {}\n".write(toFile: file, atomically: true, encoding: .utf8)

        let options = IndexStoreOptions(
            enabled: true,
            explicitPath: directory.appendingPathComponent("missing-index-store").path,
            required: true
        )
        let report = await Analyzer(configuration: Configuration()).analyze(files: [file], indexStore: options)
        #expect(report.indexUnavailable != nil)
        #expect(report.findings.isEmpty)
    }
}
