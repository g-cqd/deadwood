internal import SourceCorpus

/// Splits `0 ..< count` into contiguous ranges of at most `chunkSize` elements, via `SourceCorpus.CollectionUtilities`.
func chunkedRanges(count: Int, chunkSize: Int) -> [Range<Int>] {
    CollectionUtilities.chunkedRanges(count: count, chunkSize: chunkSize)
}
