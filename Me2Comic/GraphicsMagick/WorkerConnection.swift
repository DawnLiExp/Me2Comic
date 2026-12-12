import Darwin
import Foundation

struct EngineDescriptor: Sendable {
    let executable: URL
    let version: String

    static func probe(in bundle: Bundle = .main) async -> Result<EngineDescriptor, ProcessingError> {
        guard let url = bundle.url(forAuxiliaryExecutable: "Me2ComicWorker") else {
            return .failure(.workerMissing)
        }
        do {
            let (worker, info) = try await WorkerConnection.start(at: url)
            let exit = await worker.finish()
            try Task.checkCancellation()
            guard exit.status == 0 else { return .failure(.workerUnavailable(exit.detail)) }
            return .success(EngineDescriptor(executable: url, version: info.version))
        } catch is CancellationError {
            return .failure(.processingCancelled)
        } catch {
            return .failure(.workerUnavailable(error.localizedDescription))
        }
    }
}

/// One connection belongs to one queue consumer, with one outstanding job at a time.
struct WorkerConnection: Sendable {
    private let child: ManagedChildProcess
    private let input: FileHandle
    private let output: AsyncStream<Data>
    private let diagnostic: Task<Data, Never>

    private init(executable: URL) throws {
        let process = Process()
        process.executableURL = executable
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        input = stdin.fileHandleForWriting
        // A child can exit between its previous response and our next write.
        guard fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        child = ManagedChildProcess(process: process)
        try child.start()
        output = ProcessOutputCollector.chunks(from: stdout.fileHandleForReading)
        diagnostic = Task { await ProcessOutputCollector.stderrTail(from: stderr.fileHandleForReading) }
    }

    static func start(at executable: URL) async throws -> (WorkerConnection, WorkerInfo) {
        try Task.checkCancellation()
        let worker = try WorkerConnection(executable: executable)
        do {
            let info: WorkerInfo = try await worker.receive()
            return (worker, info)
        } catch {
            let exit = await worker.finish(terminate: true)
            try Task.checkCancellation()
            throw ImageFailure(stage: .worker, detail: exit.detail)
        }
    }

    func process(_ job: ImageJob) async throws -> ImageResult {
        try Task.checkCancellation()
        var data = try JSONEncoder().encode(job)
        data.append(0x0A)
        let request = data
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try input.write(contentsOf: request) })
            }
        }
        let result: ImageResult = try await receive()
        guard result.id == job.id else { throw CocoaError(.fileReadCorruptFile) }
        return result
    }

    private func receive<T: Decodable & Sendable>() async throws -> T {
        try await withTaskCancellationHandler {
            let value: T = try await ProcessOutputCollector.readRecord(from: output)
            try Task.checkCancellation()
            return value
        } onCancel: {
            child.cancel()
        }
    }

    func finish(terminate: Bool = false) async -> (status: Int32, detail: String) {
        if terminate { child.cancel() }
        try? input.close()
        let status = await withTaskCancellationHandler {
            await child.waitForExit()
        } onCancel: {
            child.cancel()
        }
        let data = await diagnostic.value
        let detail = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return (status, detail.isEmpty ? "Me2ComicWorker (\(status))" : detail)
    }
}
