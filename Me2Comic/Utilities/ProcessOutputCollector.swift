import Foundation

enum ProcessOutputCollector {
    static func chunks(from handle: FileHandle) -> AsyncStream<Data> {
        AsyncStream { continuation in
            continuation.onTermination = { [weak handle] _ in handle?.readabilityHandler = nil }
            handle.readabilityHandler = { file in
                let chunk = file.availableData
                if chunk.isEmpty { continuation.finish() }
                else { continuation.yield(chunk) }
            }
        }
    }

    // A response may span reads. No following response can arrive until the next request.
    static func readRecord<T: Decodable>(from chunks: AsyncStream<Data>) async throws -> T {
        var record = Data()
        for await chunk in chunks {
            record.append(chunk)
            if record.last == 0x0A {
                return try JSONDecoder().decode(T.self, from: record)
            }
        }
        try Task.checkCancellation()
        throw CocoaError(.fileReadCorruptFile)
    }

    static func stderrTail(from handle: FileHandle) async -> Data {
        let capacity = 64 * 1024
        var tail = Data()
        for await chunk in chunks(from: handle) {
            tail.append(chunk)
            if tail.count > capacity { tail = Data(tail.suffix(capacity)) }
        }
        return tail
    }
}
