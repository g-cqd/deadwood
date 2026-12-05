import AnalyzerTestKit
import Foundation
import Testing

@Suite(.serialized) struct ReportGoldenTests {
    private static let tool = "deadwood"
    private static let addedKeys: Set<String> = ["tool", "version", "runNotes", "skippedFiles", "timings"]
    private static let inputs = ["Fixtures", "Goldens/Corpus"]
    private static let testsDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    private static let goldens = testsDirectory.appending(path: "Goldens")
    private static let packageRoot = testsDirectory.deletingLastPathComponent().deletingLastPathComponent()

    private static func run(_ arguments: [String]) throws -> AnalyzerCLIRun {
        let exe = try #require(
            AnalyzerContractHarness.executable(named: tool, packageRoot: packageRoot),
            "build \(tool) first"
        )
        let scratch = FileManager.default.temporaryDirectory.appending(path: "\(tool)-golden-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let corpus = try AnalyzerContractHarness.copyGoldenCorpus(from: testsDirectory, into: scratch)
        return try AnalyzerContractHarness.run(
            executable: exe,
            arguments: ["analyze"] + inputs + ["--relative-to", ".", "--no-cache"] + arguments,
            in: corpus
        )
    }

    private static func recordedStatus(_ format: String) throws -> Int32 {
        let data = try Data(contentsOf: goldens.appending(path: "status.json"))
        let table = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Int])
        return Int32(try #require(table[format]))
    }

    private static func object(_ data: Data) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test(arguments: ["sarif", "xcode"])
    func `SARIF and xcode output are byte for byte the recorded ones`(_ format: String) throws {
        let run = try Self.run(["--format", format])
        let golden = try Data(contentsOf: Self.goldens.appending(path: "report.\(format)"))
        let output = format == "sarif" ? AnalyzerContractHarness.placeholdingSARIFRoot(run.output) : run.output
        #expect(run.status == (try Self.recordedStatus(format)))
        #expect(output == golden, "report.\(format) differs from the golden; see Goldens/")
    }

    @Test func `the baseline file is byte for byte the recorded one`() throws {
        let path = FileManager.default.temporaryDirectory.appending(
            path: "\(Self.tool)-baseline-\(UUID().uuidString).json"
        )
        defer { try? FileManager.default.removeItem(at: path) }
        let run = try Self.run(["--write-baseline", path.path])
        #expect(run.status == (try Self.recordedStatus("write-baseline")))
        #expect(try Data(contentsOf: path) == Data(contentsOf: Self.goldens.appending(path: "baseline.json")))
    }

    @Test func `JSON equals the recorded report apart from the keys ADR-0017 adds`() throws {
        let run = try Self.run(["--format", "json"])
        #expect(run.status == (try Self.recordedStatus("json")))
        let expected = try Data(contentsOf: Self.goldens.appending(path: "report.json"))
        #expect(
            try AnalyzerContractHarness.jsonEquals(actual: run.output, expected: expected, ignoringKeys: Self.addedKeys)
        )
    }

    @Test func `the envelope names the tool and lists notes and skipped files`() throws {
        let report = try Self.object(try Self.run(["--format", "json"]).output)
        #expect(report["tool"] as? String == Self.tool)
        #expect((report["version"] as? String)?.isEmpty == false)
        #expect(report["runNotes"] is [Any])
        let skipped = try #require(report["skippedFiles"] as? [[String: String]])
        let degraded = try #require(report["degradedFiles"] as? [[String: Any]])
        #expect(
            Set(skipped.filter { $0["reason"] == "degraded" }.compactMap { $0["path"] })
                == Set(degraded.compactMap { $0["path"] as? String })
        )
        #expect(report["timings"] == nil)
    }

    @Test func `the xcode summary says how many files were not checked`() throws {
        let report = try Self.object(Data(contentsOf: Self.goldens.appending(path: "report.json")))
        let degraded = Set(((report["degradedFiles"] as? [[String: Any]]) ?? []).compactMap { $0["path"] as? String })
        let run = try Self.run(["--format", "xcode"])
        if degraded.isEmpty {
            #expect(!run.errors.contains("not checked"))
        } else {
            #expect(run.errors.contains("(\(degraded.count) not checked)"))
        }
    }
}
