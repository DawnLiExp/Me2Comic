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
    private struct CommunicationError: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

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

    static func start(at executable: URL, handshakeTimeout: Duration = .seconds(15)) async throws
        -> (WorkerConnection, WorkerInfo) {
        try Task.checkCancellation()
        let worker = try WorkerConnection(executable: executable)
        do {
            // Only the initial greeting has a deadline. Cancelling receive uses
            // the same termination and reaping path as a user-initiated stop.
            let deadline = ContinuousClock.now + handshakeTimeout
            let info = try await withThrowingTaskGroup(of: WorkerInfo.self) { group in
                group.addTask { try await worker.receive() }
                group.addTask {
                    try await Task.sleep(until: deadline, clock: .continuous)
                    throw CommunicationError(reason: String(localized: "WorkerHandshakeTimeout"))
                }
                defer { group.cancelAll() }
                guard let greeting = try await group.next() else { throw CancellationError() }
                return greeting
            }
            try Task.checkCancellation()
            return (worker, info)
        } catch {
            let exit = await worker.finish(after: error)
            try Task.checkCancellation()
            throw CommunicationError(reason: exit.detail)
        }
    }

    func process(_ job: ImageJob) async throws -> ImageResult {
        try Task.checkCancellation()
        var data = try JSONEncoder().encode(job)
        data.append(0x0A)
        let request = data
        do {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result { try input.write(contentsOf: request) })
                }
            }
        } catch {
            throw CommunicationError(reason: String(format: String(localized: "WorkerRequestWriteFailed"),
                                                    error.localizedDescription))
        }
        let result: ImageResult = try await receive()
        guard result.id == job.id else {
            throw CommunicationError(reason: String(localized: "WorkerResponseIDMismatch"))
        }
        return result
    }

    private func receive<T: Decodable & Sendable>() async throws -> T {
        try await withTaskCancellationHandler {
            do {
                let value: T = try await ProcessOutputCollector.readRecord(from: output)
                try Task.checkCancellation()
                return value
            } catch is DecodingError {
                throw CommunicationError(reason: String(localized: "WorkerInvalidResponse"))
            } catch CocoaError.fileReadCorruptFile {
                throw CommunicationError(reason: String(localized: "WorkerIncompleteResponse"))
            }
        } onCancel: {
            child.cancel()
        }
    }

    func finish(after error: Error? = nil) async -> (status: Int32, detail: String) {
        if error != nil { child.cancel() }
        try? input.close()
        let status = await withTaskCancellationHandler {
            await child.waitForExit()
        } onCancel: {
            child.cancel()
        }
        let data = await diagnostic.value
        let stderr = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        var details = [String]()
        if let error, !(error is CancellationError) { details.append(error.localizedDescription) }
        if !stderr.isEmpty { details.append(stderr) }
        if status != 0 { details.append("Me2ComicWorker (\(status))") }
        return (status, details.joined(separator: " · "))
    }
}
