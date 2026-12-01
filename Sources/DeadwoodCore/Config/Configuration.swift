internal import AemiJSON
public import AnalyzerConfiguration
public import ProjectModel
public import SourceCorpus

#if canImport(FoundationEssentials)
    import FoundationEssentials
#else
    import Foundation
#endif

/// Analyzer configuration, loadable from `.deadwood.json`.
///
/// Malformed configuration is a hard, typed failure — the analyzer fails
/// closed rather than running with rules silently dropped.
public struct Configuration: Sendable, Codable, Equatable {
    public struct RuleSettings: Sendable, Codable, Equatable {
        public var enabled: Bool?
        public var severity: Severity?

        public init(enabled: Bool? = nil, severity: Severity? = nil) {
            self.enabled = enabled
            self.severity = severity
        }
    }

    /// Keyed by `RuleID` raw value. Unknown keys are rejected at load time so
    /// a typo can't silently disable nothing.
    public var rules: [String: RuleSettings]
    /// Paths whose findings are not reported (ADR-0008, shared by every tool): an entry without `*`, `?` or `[` is a
    /// substring of the path; one with them is a glob relative to ``root``, `/` anchoring it there
    /// (`SourceCorpus.PathFilter`). Excluded files are still read: their references keep other code alive.
    public var exclude: [String]
    /// The directory `exclude` globs are relative to: the configuration file's, set by ``load(path:)``. Not part of
    /// the file, nor of the cache key.
    public var root: String?
    /// Production mode: corpus reachability runs twice (with and without
    /// test roots); declarations only tests can reach get the
    /// `referenced-only-by-tests` rule. Absent means off.
    public var production: Bool?
    /// Glob deciding which files count as test files in production mode;
    /// absent uses the built-in `**/Tests/**` + `**/*Tests.swift`
    /// heuristics.
    public var testsGlob: String?
    /// Regions (comma-separated: `preview,debug,test,mock,generated,script`,
    /// or `all`) to treat as first-class code: dead code inside them is
    /// reported like any other, and a preview/debug-only note is promoted to
    /// a normal finding — never a root, which stays rooted regardless. The
    /// same key, with the same values, in deadwood, arcleak and dolly.
    public var includeRegions: String?
    /// Regions to keep out of scope even if `includeRegions` (or `all`)
    /// names them; wins where the two disagree about the same region.
    public var excludeRegions: String?

    private enum CodingKeys: String, CodingKey {
        case rules, exclude, production, testsGlob, includeRegions, excludeRegions
    }

    /// Decodes a partial configuration.
    ///
    /// `rules` and `exclude` are non-optional with memberwise defaults, so the
    /// synthesized `Codable` conformance made both *required* on the wire: a
    /// config supplying only `exclude` was rejected with
    /// `keyNotFound: "rules"`. Every key is optional here, matching what the
    /// memberwise initializer already implies — which is what a CI config
    /// setting nothing but an exclude list needs.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.rules =
            try container.decodeIfPresent([String: RuleSettings].self, forKey: .rules) ?? [:]
        self.exclude = try container.decodeIfPresent([String].self, forKey: .exclude) ?? []
        self.production = try container.decodeIfPresent(Bool.self, forKey: .production)
        self.testsGlob = try container.decodeIfPresent(String.self, forKey: .testsGlob)
        self.includeRegions = try container.decodeIfPresent(String.self, forKey: .includeRegions)
        self.excludeRegions = try container.decodeIfPresent(String.self, forKey: .excludeRegions)
    }

    public init(
        rules: [String: RuleSettings] = [:],
        exclude: [String] = [],
        production: Bool? = nil,
        testsGlob: String? = nil,
        includeRegions: String? = nil,
        excludeRegions: String? = nil
    ) {
        self.rules = rules
        self.exclude = exclude
        self.production = production
        self.testsGlob = testsGlob
        self.includeRegions = includeRegions
        self.excludeRegions = excludeRegions
    }

    /// Whether production mode is on.
    public var isProductionMode: Bool { production ?? false }

    /// The parsed region selection; throws on an unknown region name from
    /// either key.
    public func regionSelection() throws(UnknownRegionName) -> RegionSelection {
        try RegionSelection(include: includeRegions, exclude: excludeRegions)
    }

    public static let `default` = Configuration()

    /// What the shared configuration reader checks this tool's keys against (ADR-0020); the shared keys are its own.
    public static let sharedReading = SharedConfiguration.Tool(
        name: ToolInfo.name,
        fileName: ".deadwood.json",
        keys: ["rules", "production", "testsGlob"]
    )

    /// The configuration of a run (ADR-0020): `explicit` (`--config`) or the configuration directory's
    /// `.swift-analyzers.json` and `.deadwood.json`, merged, every key checked; the built-in default when there is none.
    public static func resolve(
        explicit: String?,
        currentDirectory: String,
        analyzedPaths: [String]
    ) throws(DeadwoodError) -> (configuration: Configuration, sources: SharedConfiguration.Resolved) {
        let resolved: SharedConfiguration.Resolved
        do {
            resolved = try SharedConfiguration.resolve(
                for: sharedReading,
                explicit: explicit,
                currentDirectory: currentDirectory,
                analyzedPaths: analyzedPaths
            )
        } catch .unreadable(let path, let reason) {
            throw .configurationUnreadable(path: path, underlying: reason)
        } catch {
            throw .configurationInvalid(path: error.path, detail: error.reason)
        }
        guard let directory = resolved.directory, let last = resolved.sources.last else { return (.default, resolved) }
        let configuration = try decoded(Data(resolved.json), path: last.path, root: directory)
        return (configuration, resolved)
    }

    /// The configuration in the file at `path`, read as `--config` reads it.
    public static func load(path: String) throws(DeadwoodError) -> Configuration {
        try resolve(
            explicit: path,
            currentDirectory: FileManager.default.currentDirectoryPath,
            analyzedPaths: []
        ).configuration
    }

    /// `data` decoded and checked: rule ids, value ranges, region names. `root` anchors `exclude` globs.
    static func decoded(_ data: Data, path: String, root: String) throws(DeadwoodError) -> Configuration {
        var config: Configuration
        do {
            config = try AemiJSON.JSONDecoder().decode(Configuration.self, from: [UInt8](data))
        } catch {
            throw .configurationInvalid(path: path, detail: String(describing: error))
        }
        config.root = root
        if let bogus = config.rules.keys.first(where: { RuleID(rawValue: $0) == nil }) {
            throw .configurationInvalid(path: path, detail: "unknown rule id \"\(bogus)\"")
        }
        do {
            _ = try config.regionSelection()
        } catch {
            throw .configurationInvalid(path: path, detail: error.description)
        }
        return config
    }

    public func isEnabled(_ rule: RuleID) -> Bool {
        rules[rule.rawValue]?.enabled ?? rule.enabledByDefault
    }

    public func severity(for rule: RuleID) -> Severity {
        rules[rule.rawValue]?.severity ?? rule.defaultSeverity
    }

    /// `exclude` as one filter; build it once for many paths.
    public var pathFilter: PathFilter { PathFilter(exclude, root: root) }

    /// Whether `exclude` keeps findings in `path` out of the report.
    public func isExcluded(path: String) -> Bool {
        pathFilter.excludes(path)
    }
}
