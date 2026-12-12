import Foundation

struct BatchImageProcessor: Sendable {
    let executable: URL
    let parameters: ProcessingParameters
    let cancellationToken: ProcessingCancellationToken
    let logger: (@Sendable (String, LogLevel, String?) -> Void)?

    typealias Completion = @MainActor @Sendable (URL, ImageFailure?) -> Void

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
                                guard let plan = plans[input] else {
                                    await onResult(input, ImageFailure(stage: .read, detail: ""))
                                    continue
                                }
                                let failure: ImageFailure?
                                switch plan {
                                case .success(let image): failure = try await consumer.process(image)
                                case .failure(let error): failure = error
                                }
                                await onResult(input, failure)
                            }
                            await queue.markCompleted()
                        }
                    } catch {
                        _ = await consumer.worker?.finish(terminate: true)
                        throw error
                    }
                    _ = await consumer.worker?.finish()
                }
            }
            // Propagate startup failures immediately, cancelling sibling consumers.
            for try await _ in group {}
        }
    }

    // Reserve names in input order before concurrent work can change who wins a
    // collision (e.g. "cover-1.jpg" and the right page of "cover.png").
    private func prepare(_ batches: [BatchTask]) async throws -> [URL: Result<ImagePlan, ImageFailure>] {
        let inputs = batches.flatMap(\.images)
        let dimensions = await ImageIOHelper.getBatchImageDimensionsAsync(
            imagePaths: inputs.map(\.path),
            asyncCancellationCheck: { await cancellationToken.canContinue() },
            logger: logger
        )
        guard await cancellationToken.canContinue() else { throw CancellationError() }

        let paths = PathCollisionManager(logger: logger)
        var originals = Set<String>()
        for url in inputs {
            try Task.checkCancellation()
            originals.insert(url.resolvingSymlinksInPath().path.lowercased())
        }
        var plans: [URL: Result<ImagePlan, ImageFailure>] = [:]
        for batch in batches {
            for input in batch.images {
                try Task.checkCancellation()
                guard let size = dimensions[input.path] else { continue }
                let folder = batch.outputDir.appendingPathComponent(input.deletingLastPathComponent().lastPathComponent)
                let plan = await ImagePlan.make(
                    input: input, dimensions: size, directory: folder, duplicate: batch.needsExtension(for: input),
                    parameters: parameters, paths: paths
                )
                if plan.destinations.contains(where: { originals.contains($0.resolvingSymlinksInPath().path.lowercased()) }) {
                    plans[input] = .failure(ImageFailure(stage: .inputConflict, detail: ""))
                } else {
                    plans[input] = .success(plan)
                }
            }
        }
        return plans
    }

    private struct Consumer {
        let executable: URL
        var worker: WorkerConnection?

        mutating func process(_ plan: ImagePlan) async throws -> ImageFailure? {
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
                let exit = await connection.finish(terminate: true)
                worker = nil
                try Task.checkCancellation()
                return ImageFailure(stage: .worker, detail: exit.detail)
            }

            try Task.checkCancellation()
            if let failure = result.failure { return failure }
            do {
                try plan.commit()
                return nil
            } catch is CancellationError {
                throw CancellationError()
            } catch let failure as ImageFailure {
                return failure
            } catch {
                return ImageFailure(stage: .commit, detail: error.localizedDescription)
            }
        }
    }
}
