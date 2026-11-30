//  Lifted from SwiftStaticAnalysis (MIT) — Concurrency/TaskBackedAsyncStream.swift.
//  `BackpressuredChannelStream` (AsyncChannel-backed) is deleted — it was the
//  sole swift-async-algorithms dependent and nothing in deadwood streams
//  with backpressure.

// MARK: - TaskBackedAsyncStream

/// Creates `AsyncStream` values backed by a cancellable task.
// @dw:accept unused-transitively -- retained concurrency primitive from the lift contract; exercised by tests
enum TaskBackedAsyncStream {
    /// Default in-flight buffer for `makeStream`. 256 elements caps memory
    /// pressure for streaming analysis results without throttling typical
    /// producers.
    static let defaultBufferSize = 256

    /// Create a stream whose producer task is cancelled when iteration
    /// terminates early.
    ///
    /// The default buffering policy is `.bufferingNewest(defaultBufferSize)`
    /// rather than `.unbounded`: with a slow consumer, the producer would
    /// otherwise buffer forever. Note `.bufferingNewest` is "buffer + drop
    /// oldest under overflow", not true backpressure.
    // @dw:accept unused-function -- retained concurrency primitive from the lift contract; exercised by tests
    static func makeStream<Element>(
        bufferingPolicy: AsyncStream<Element>.Continuation.BufferingPolicy =
            .bufferingNewest(TaskBackedAsyncStream.defaultBufferSize),
        operation: @escaping @Sendable (AsyncStream<Element>.Continuation) async -> Void
    ) -> AsyncStream<Element> {
        AsyncStream(bufferingPolicy: bufferingPolicy) { continuation in
            let task = Task {
                await operation(continuation)
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}
