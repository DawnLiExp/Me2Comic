import Foundation

struct BatchImageProcessor: Sendable {
    let executable: URL
    let parameters: ProcessingParameters
    let cancellationToken: ProcessingCancellationToken
    let logger: (@Sendable (String, LogLevel, String?) -> Void)?

    typealias Completion = @MainActor @Sendable (URL, Result<[URL], ImageFailure>) -> Void

    /// Both entry points schedule all books for one output root in a single worker pool.
    @MainActor
    static func process(_ scans: [DirectoryScanResult], outputDir: URL, parameters: ProcessingParameters,
                        executable: URL, cancellationToken: ProcessingCancellationToken,
                        logger: any LoggingProtocol, onResult: @escaping Completion) async throws {
        let total = scans.reduce(0) { $0 + $1.imageFiles.count }
        guard total > 0 else { return }
        let (threads, batchSize) = AutoParameterCalculator(logger: logger).determineParameters(
            parameters: parameters, totalImages: total, hasHighResolution: scans.contains(where: \.isHighResolution)
        )
        try FileSystemHelper.createOutputDirectories(scanResults: scans, outputDir: outputDir).get()
        let batches = BatchTaskOrganizer(logger: logger).prepareBatchTasks(
            scanResults: scans, outputDir: outputDir, parameters: parameters,
            effectiveThreadCount: threads, effectiveBatchSize: batchSize
        )
        let processor = BatchImageProcessor(executable: executable, parameters: parameters,
                                            cancellationToken: cancellationToken) {
            logger.log($0, level: $1, source: $2)
        }
        try await processor.run(batches, concurrency: threads, onResult: onResult)
    }

    func run(_ batches: [BatchTask], concurrency: Int, onResult: @escaping Completion) async throws {
        let plans = try await prepare(batches)
        let queue = TaskQueue(logger: logger)
        await queue.initialize(with: batches)

        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<min(concurrency, batches.count) {
                group.addTask {
                    var consumer = Consumer(executable: executable)
                    do {
                        while let batch = await queue.getNextTask(threadId: index) {
                            for input in batch.images {
                                try Task.checkCancellation()
                                let result: Result<[URL], ImageFailure>
                                switch plans[input] {
                                case .success(let image): result = try await consumer.process(image)
                                case .failure(let error): result = .failure(error)
                                case nil: result = .failure(ImageFailure(stage: .read, detail: ""))
                                }
                                await onResult(input, result)
                            }
                            await queue.markCompleted()
                        }
                    } catch {
                        await consumer.finish(after: error)
                        throw error
                    }
                    await consumer.finish()
                }
            }
            // Propagate startup failures immediately, cancelling sibling consumers.
            for try await _ in group {}
        }
    }

    // Reserve names across all batches before any worker can start writing.
    private func prepare(_ batches: [BatchTask]) async throws -> [URL: Result<ImagePlan, ImageFailure>] {
        let inputs = batches.flatMap(\.images)
        let dimensions = await ImageIOHelper.getBatchImageDimensionsAsync(
            imagePaths: inputs.map(\.path),
            asyncCancellationCheck: { await cancellationToken.canContinue() },
            logger: logger
        )
        guard await cancellationToken.canContinue() else { throw CancellationError() }

        var originals = Set<String>()
        for url in inputs {
            try Task.checkCancellation()
            originals.insert(url.resolvingSymlinksInPath().path.lowercased())
        }
        var prepared: [(input: URL, plan: ImagePlan)] = []
        prepared.reserveCapacity(inputs.count)
        for batch in batches {
            for input in batch.images {
                try Task.checkCancellation()
                guard let size = dimensions[input.path] else { continue }
                let folder = batch.outputDir.appendingPathComponent(input.deletingLastPathComponent().lastPathComponent)
                let plan = ImagePlan.make(
                    input: input, dimensions: size, directory: folder, duplicate: batch.needsExtension(for: input),
                    parameters: parameters
                )
                prepared.append((input, plan))
            }
        }

        try PathCollisionManager.resolve(&prepared)
        var plans: [URL: Result<ImagePlan, ImageFailure>] = [:]
        for (input, plan) in prepared {
            try Task.checkCancellation()
            if plan.destinations.contains(where: { originals.contains($0.resolvingSymlinksInPath().path.lowercased()) }) {
                plans[input] = .failure(ImageFailure(stage: .inputConflict, detail: ""))
            } else {
                plans[input] = .success(plan)
            }
        }
        return plans
    }

    private struct Consumer {
        let executable: URL
        private var worker: WorkerConnection?

        init(executable: URL) { self.executable = executable }

        @discardableResult
        mutating func finish(after error: Error? = nil) async -> String {
            guard let worker else { return "" }
            self.worker = nil
            return await worker.finish(after: error).detail
        }

        mutating func process(_ plan: ImagePlan) async throws -> Result<[URL], ImageFailure> {
            let connection: WorkerConnection
            if let worker {
                connection = worker
            } else {
                do {
                    (connection, _) = try await WorkerConnection.start(at: executable)
                } catch {
                    try Task.checkCancellation()
                    throw ProcessingError.workerUnavailable(error.localizedDescription)
                }
                worker = connection
            }

            defer { plan.discardStagedFiles() }
            let result: ImageResult
            do {
                result = try await connection.process(plan.job)
            } catch {
                // Reap before cleaning files. Never repeat the job that crashed the worker.
                let detail = await finish(after: error)
                try Task.checkCancellation()
                return .failure(ImageFailure(stage: .worker, detail: detail))
            }

            try Task.checkCancellation()
            if let failure = result.failure { return .failure(failure) }
            do {
                try plan.commit()
                return .success(plan.destinations)
            } catch is CancellationError {
                throw CancellationError()
            } catch let failure as ImageFailure {
                return .failure(failure)
            } catch {
                return .failure(ImageFailure(stage: .commit, detail: error.localizedDescription))
            }
        }
    }
}
