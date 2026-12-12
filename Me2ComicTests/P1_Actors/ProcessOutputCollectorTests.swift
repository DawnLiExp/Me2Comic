import Foundation
import Testing
@testable import Me2Comic

@Suite("Worker 管道")
struct ProcessOutputCollectorTests {
    @Test("JSON 记录允许跨多次读取")
    func fragmentedRecord() async throws {
        let bytes = try JSONEncoder().encode(WorkerInfo(version: "处理引擎")) + Data([10])
        let chunks = AsyncStream<Data> { stream in
            for byte in bytes { stream.yield(Data([byte])) }
            stream.finish()
        }
        let info: WorkerInfo = try await ProcessOutputCollector.readRecord(from: chunks)
        #expect(info.version == "处理引擎")
    }

    @Test("遇到截断的记录不能确认本张图片成功")
    func incompleteRecord() async {
        let chunks = AsyncStream<Data> { stream in
            stream.yield(Data(#"{"version":"cut"}"#.utf8))
            stream.finish()
        }
        await #expect(throws: CocoaError.self) {
            let _: WorkerInfo = try await ProcessOutputCollector.readRecord(from: chunks)
        }
    }

    @Test("排空大量诊断信息，仅保留末尾 64 KiB", .timeLimit(.minutes(1)))
    func stderrTail() async throws {
        let pipe = Pipe()
        let data = Data(repeating: 1, count: 200_000) + Data("last".utf8)
        async let tail = ProcessOutputCollector.stderrTail(from: pipe.fileHandleForReading)
        try await Task.detached {
            try pipe.fileHandleForWriting.write(contentsOf: data)
            try pipe.fileHandleForWriting.close()
        }.value
        let result = await tail
        #expect(result == Data(data.suffix(64 * 1024)))
    }
}
