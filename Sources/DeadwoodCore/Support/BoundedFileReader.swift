internal import SourceCorpus

#if canImport(FoundationEssentials)
    internal import FoundationEssentials
#else
    internal import Foundation
#endif

enum BoundedFileReader {
    static let configByteCap = SourceCorpus.BoundedFileReader.configByteCap

    static func read(path: String, cap: Int = configByteCap) throws(DeadwoodError) -> Data {
        try SourceCorpus.BoundedFileReader.readConfiguration(path: path, cap: cap, as: DeadwoodError.self)
    }
}
