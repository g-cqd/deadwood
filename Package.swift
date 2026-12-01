// swift-tools-version: 6.4
import PackageDescription

let strictSwiftSettings: [SwiftSetting] = [
    .treatAllWarnings(as: .error),
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InternalImportsByDefault"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .strictMemorySafety(),
]

let package = Package(
    name: "deadwood",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "DeadwoodCore", targets: ["DeadwoodCore"]),
        .executable(name: "deadwood", targets: ["deadwood"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-syntax.git", exact: "604.0.0"),
        .package(url: "https://github.com/apple/swift-argument-parser.git", exact: "1.8.2"),
        .package(url: "https://github.com/apple/swift-system.git", exact: "1.9.0"),
        .package(
            url: "https://github.com/swiftlang/indexstore-db.git",
            revision: "0390867818c28241af4650eb4ef29af5669335a3"
        ),
        .package(
            url: "https://github.com/g-cqd/AemiJSON.git",
            revision: "1889f9e4697a39df43ef8c1ddaae66b60d008e02"
        ),
        .package(
            url: "https://github.com/g-cqd/AemiProtobuf.git",
            revision: "26c2a996442d1607370ea52610f97fe69fcddd8e"
        ),
        .package(
            url: "https://github.com/g-cqd/AemiRegex.git",
            revision: "40377392114d22be1af942a03b4fb8d235026363"
        ),
        .package(
            url: "https://github.com/g-cqd/AnalyzerKit.git",
            revision: "76c3f02b867de07f0a145b2568f5587f020eaeb9"
        ),
    ],
    targets: [
        .target(
            name: "DeadwoodCore",
            dependencies: [
                .product(name: "ProjectModel", package: "AnalyzerKit"),
                .product(name: "AemiRegex", package: "AemiRegex"),
                .product(name: "CorpusScan", package: "AnalyzerKit"),
                .product(name: "SymbolFacts", package: "AnalyzerKit"),
                .product(name: "IndexStoreSupport", package: "AnalyzerKit", condition: .when(platforms: [.macOS])),
                .product(name: "AnalyzerConfiguration", package: "AnalyzerKit"),
                .product(name: "SourceCorpus", package: "AnalyzerKit"),
                .product(name: "Suppression", package: "AnalyzerKit"),
                .product(name: "ReportSupport", package: "AnalyzerKit"),
                .product(name: "SemanticEmbedding", package: "AnalyzerKit"),
                .product(name: "ControlFlow", package: "AnalyzerKit"),
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
                .product(name: "SwiftOperators", package: "swift-syntax"),
                .product(
                    name: "IndexStoreDB",
                    package: "indexstore-db",
                    condition: .when(platforms: [.macOS])
                ),
                .product(name: "AemiProtobuf", package: "AemiProtobuf"),
                .product(name: "AemiProtobufCore", package: "AemiProtobuf"),

                .product(name: "AemiJSON", package: "AemiJSON"),
            ],
            swiftSettings: strictSwiftSettings
        ),
        .executableTarget(
            name: "deadwood",
            dependencies: [
                "DeadwoodCore",
                .product(name: "AnalyzerCLI", package: "AnalyzerKit"),
                .product(name: "SourceCorpus", package: "AnalyzerKit"),
                .product(name: "CorpusScan", package: "AnalyzerKit"),
                .product(name: "ReportSupport", package: "AnalyzerKit"),
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "SystemPackage", package: "swift-system"),
            ],
            swiftSettings: strictSwiftSettings
        ),
        .testTarget(
            name: "DeadwoodCoreTests",
            dependencies: [
                "DeadwoodCore", .product(name: "SourceCorpus", package: "AnalyzerKit"),
                .product(name: "Suppression", package: "AnalyzerKit"),
                .product(name: "ReportSupport", package: "AnalyzerKit"),
                .product(name: "CorpusScan", package: "AnalyzerKit"),
                .product(name: "SymbolFacts", package: "AnalyzerKit"),
                .product(name: "AemiJSON", package: "AemiJSON"),
                .product(name: "AemiProtobuf", package: "AemiProtobuf"),
                .product(name: "WordPiece", package: "AnalyzerKit"),
                .product(name: "SemanticEmbedding", package: "AnalyzerKit"),
            ],
            exclude: ["Goldens"],
            resources: [.copy("Fixtures")],
            swiftSettings: strictSwiftSettings
        ),
    ],
    swiftLanguageModes: [.v6]
)
