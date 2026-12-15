import Foundation
import Observation

struct ProcessingSummary: Sendable {
    let success: Int
    let failed: Int
    let unreadableDirectories: Int

    var message: String {
        if unreadableDirectories > 0 {
            return String(format: String(localized: "ProcessingIncompleteDirectories"),
                          success, failed, unreadableDirectories)
        }
        if failed > 0 {
            return String(format: String(localized: "ProcessingCompleteWithFailures"), success, failed)
        }
        return String(format: String(localized: "ProcessingCompleteSuccess"), success)
    }
}

enum EngineStatus {
    case checking
    case ready(EngineDescriptor)
    case failed(ProcessingError)

    var isChecking: Bool { if case .checking = self { true } else { false } }
    var engine: EngineDescriptor? { if case .ready(let value) = self { value } else { nil } }
}

/// Coordinates one window's engine probe, run and cancellation.
@MainActor
@Observable
class ImageProcessor {
    private let stateManager: ProcessingStateManager
    let logger: ProcessingLogger
    private let detector: @Sendable () async -> Result<EngineDescriptor, ProcessingError>
    private let notify: @Sendable (ProcessingSummary, String) async throws -> Void
    private var detectionTask: Task<Void, Never>?
    private var detectionID = UUID()
    private(set) var engineStatus: EngineStatus = .checking
    private var activeProcessingTask: Task<Void, Never>?
    private var stopTask: Task<Void, Never>?
    private var activeCancellationToken: ProcessingCancellationToken?

    private(set) var isStopping = false
    var isClosing = false
    var hasActiveWork: Bool { activeProcessingTask != nil || isStopping }

    init(stateManager: ProcessingStateManager, logger: ProcessingLogger,
         detector: @escaping @Sendable () async -> Result<EngineDescriptor, ProcessingError> = {
             await EngineDescriptor.probe()
         },
         notify: @escaping @Sendable (ProcessingSummary, String) async throws -> Void = { summary, elapsed in
             try await NotificationManager().sendNotification(
                 title: String(localized: "ProcessingCompleteTitle"), subtitle: summary.message, body: elapsed
             )
         }) {
        self.stateManager = stateManager
        self.logger = logger
        self.detector = detector
        self.notify = notify
    }

    func checkEngine() {
        guard detectionTask == nil, !hasActiveWork, !isClosing else { return }
        let requestID = UUID()
        detectionID = requestID
        engineStatus = .checking
        detectionTask = Task {
            let result = await detector()
            guard !Task.isCancelled, detectionID == requestID else { return }
            switch result {
            case .success(let engine):
                engineStatus = .ready(engine)
            case .failure(let error):
                engineStatus = .failed(error)
                logger.logError(error.localizedDescription, source: "ImageProcessor")
            }
            detectionTask = nil
        }
    }

    func waitForDetection() async { await detectionTask?.value }

    @discardableResult
    func cancelDetection() -> Task<Void, Never>? {
        let previous = detectionTask
        detectionID = UUID()
        detectionTask?.cancel()
        detectionTask = nil
        return previous
    }

    func stopProcessing() {
        _ = beginCancellation()
    }

    func cancelAndWait() async {
        let detection = cancelDetection()
        let cleanup = beginCancellation()
        await detection?.value
        await cleanup?.value
    }

    private func beginCancellation() -> Task<Void, Never>? {
        if let stopTask { return stopTask }
        guard let task = activeProcessingTask else { return nil }
        isStopping = true
        task.cancel()
        let token = activeCancellationToken
        let cleanup = Task {
            await token?.cancel()
            await task.value
            activeProcessingTask = nil
            activeCancellationToken = nil
            stateManager.stopProcessing()
            isStopping = false
            stopTask = nil
            logger.logWarning(String(localized: "ProcessingStopped"), source: "ImageProcessor")
        }
        stopTask = cleanup
        return cleanup
    }

    func processImages(inputDir: URL, outputDir: URL, parameters: ProcessingParameters) {
        guard !hasActiveWork, !isClosing, let engine = engineStatus.engine else { return }
        let token = ProcessingCancellationToken()
        activeCancellationToken = token
        stateManager.startProcessing()
        logger.logStartParameters(parameters)

        activeProcessingTask = Task {
            defer {
                if !isStopping {
                    activeProcessingTask = nil
                    activeCancellationToken = nil
                }
            }
            do {
                try await run(inputDir: inputDir, outputDir: outputDir, parameters: parameters,
                              engine: engine, token: token)
            } catch is CancellationError {
                // The cancellation owner resets the UI after every worker is gone.
            } catch {
                guard !Task.isCancelled else { return }
                if let error = error as? ProcessingError, case .workerUnavailable = error {
                    engineStatus = .failed(error)
                }
                logger.logError(error.localizedDescription, source: "ImageProcessor")
                stateManager.stopProcessing()
            }
        }
    }

    private func run(inputDir: URL, outputDir: URL, parameters: ProcessingParameters,
                     engine: EngineDescriptor, token: ProcessingCancellationToken) async throws {
        let log = LoggerFactory.createLoggerClosure(from: logger)
        let analyzer = DirectoryAnalyzer(logHandler: log, isProcessingCheck: { await token.canContinue() })
        let analysis = await analyzer.analyzeAsync(inputDir: inputDir, widthThreshold: parameters.widthThreshold)
        try Task.checkCancellation()
        for failure in analysis.failures.values {
            logger.logError(failure.localizedDescription)
        }
        let scans = analysis.books
        let total = scans.reduce(0) { $0 + $1.imageFiles.count }
        guard total > 0 else {
            if !analysis.failures.isEmpty { await complete(analysis) }
            stateManager.stopProcessing()
            return
        }

        let destinations = scans.map { outputDir.appendingPathComponent($0.directoryURL.lastPathComponent, isDirectory: true) }
        try FileSystemHelper.validateDirectories(inputs: analysis.inputs, destinations: destinations)
        stateManager.setTotalImages(total)
        logger.appendLog(String(format: String(localized: "TotalImagesToProcess"), total))
        try await BatchImageProcessor.process(
            scans, outputDir: outputDir, parameters: parameters, executable: engine.executable,
            cancellationToken: token, logger: logger, onResult: stateManager.record
        )
        try Task.checkCancellation()
        await complete(analysis)
    }

    private func complete(_ analysis: DirectoryAnalysis) async {
        let duration = logger.formatProcessingTime(stateManager.getElapsedTime())
        let success = stateManager.successCount
        let failed = stateManager.failedCount
        let summary = ProcessingSummary(success: success, failed: failed, unreadableDirectories: analysis.failures.count)
        var globalCount = 0
        for scan in analysis.books {
            let count = stateManager.successfulByDirectory[scan.directoryURL, default: 0]
            if scan.category == .globalBatch {
                globalCount += count
            } else if count == scan.imageFiles.count {
                logger.logSuccess(String(format: String(localized: "ProcessedSubdir"), scan.directoryURL.lastPathComponent))
            }
        }
        if globalCount > 0 {
            logger.logSuccess(String(format: String(localized: "CompletedGlobalBatchWithCount"), globalCount))
        }

        if failed > 0 {
            for (file, error) in stateManager.failureDetails {
                let name = file.deletingLastPathComponent().lastPathComponent + "/" + file.lastPathComponent
                logger.logError("\(name) — \(error.localizedDescription)")
            }
            let remaining = failed - stateManager.failureDetails.count
            if remaining > 0 { logger.logError(String(format: String(localized: "MoreFailedImages"), remaining)) }
        }
        if failed > 0 || !analysis.failures.isEmpty {
            logger.logError(summary.message)
        } else {
            logger.logSuccess(summary.message)
        }
        logger.appendLog(duration)
        guard !Task.isCancelled else { return }
        stateManager.markTasksFinished()
        try? await notify(summary, duration)
    }
}
