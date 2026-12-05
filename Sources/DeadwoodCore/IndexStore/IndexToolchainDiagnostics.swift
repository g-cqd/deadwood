#if canImport(IndexStoreSupport)
    @_exported public import IndexStoreSupport
#else
    public enum IndexToolchainDiagnostics {
        public static func resolve() async -> [String] {
            ["index-store toolchain resolution is macOS-only"]
        }
    }
#endif
