import Foundation
import Observation

@MainActor
@Observable
final class ProcessingStateManager {
    private(set) var isProcessing = false
    private(set) var totalImagesToProcess = 0
    private(set) var successCount = 0
    private(set) var failedCount = 0
    private(set) var failureDetails: [(URL, ImageFailure)] = []
    private(set) var successfulByDirectory: [URL: Int] = [:]
    private var startedAt = Date()
    private var completionTask: Task<Void, Never>?

    var currentProcessedImages: Int { successCount + failedCount }
    var processingProgress: Double {
        guard totalImagesToProcess > 0 else { return 0 }
        return Double(currentProcessedImages) / Double(totalImagesToProcess)
    }

    func startProcessing() {
        completionTask?.cancel()
        isProcessing = true
        startedAt = Date()
        totalImagesToProcess = 0
        successCount = 0
        failedCount = 0
        failureDetails.removeAll()
        successfulByDirectory.removeAll()
    }

    func stopProcessing() {
        completionTask?.cancel()
        completionTask = nil
        isProcessing = false
    }

    func setTotalImages(_ count: Int) {
        totalImagesToProcess = count
    }

    func record(_ input: URL, result: Result<[URL], ImageFailure>) {
        if case .failure(let failure) = result {
            failedCount += 1
            if failureDetails.count < 10 { failureDetails.append((input, failure)) }
        } else {
            successCount += 1
            successfulByDirectory[input.deletingLastPathComponent(), default: 0] += 1
        }
    }

    func getElapsedTime() -> Int {
        Int(Date().timeIntervalSince(startedAt))
    }

    func markTasksFinished() {
        completionTask?.cancel()
        completionTask = Task {
            do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
            isProcessing = false
            completionTask = nil
        }
    }
}
