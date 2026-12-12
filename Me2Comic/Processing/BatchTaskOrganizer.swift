//
//  BatchTaskOrganizer.swift
//  Me2Comic
//
//  批任务组织：任务拆分、批大小计算、独立目录优化分配
//

import Foundation

// MARK: - Types

struct BatchTask: Sendable {
    let images: [URL]
    let outputDir: URL
    let priority: TaskPriority
    // Include the directory in the key so a collision in one book never renames another.
    let duplicateBaseNames: Set<String>

    func needsExtension(for image: URL) -> Bool {
        duplicateBaseNames.contains(image.deletingPathExtension().path.lowercased())
    }
}

/// Organizes images into batch processing tasks
@MainActor
class BatchTaskOrganizer {
    // MARK: - Properties
    
    private let logger: any LoggingProtocol
    
    // MARK: - Constants
    
    private enum Constants {
        static let autoModeThreadCount = 0
        static let maxBatchSize = 1000
    }
    
    // MARK: - Initialization
    
    init(logger: any LoggingProtocol) {
        self.logger = logger
        
        #if DEBUG
        logger.logDebug("BatchTaskOrganizer initialized", source: "BatchTaskOrganizer")
        #endif
    }
    
    // MARK: - Public Methods
    
    func prepareBatchTasks(
        scanResults: [DirectoryScanResult],
        outputDir: URL,
        parameters: ProcessingParameters,
        effectiveThreadCount: Int,
        effectiveBatchSize: Int
    ) -> [BatchTask] {
        var tasks: [BatchTask] = []
        func append(_ images: [URL], size: Int, priority: TaskPriority) {
            let duplicates = computeDuplicateBaseNames(from: images)
            for batch in splitIntoBatches(images, batchSize: size) {
                tasks.append(BatchTask(images: batch, outputDir: outputDir,
                                       priority: priority, duplicateBaseNames: duplicates))
            }
        }

        for result in scanResults where result.category == .isolated {
            let name = result.directoryURL.lastPathComponent
            logger.appendLog(String(format: String(localized: "StartProcessingSubdir"), name))
            let size = calculateIsolatedBatchSize(
                imageCount: result.imageFiles.count,
                threadCount: effectiveThreadCount,
                isAuto: parameters.threadCount == Constants.autoModeThreadCount,
                defaultSize: parameters.batchSize
            )
            append(result.imageFiles, size: size, priority: .high)
        }

        let global = scanResults.filter { $0.category == .globalBatch }
        if !global.isEmpty { logger.appendLog(String(localized: "StartProcessingGlobalBatch")) }
        for highResolution in [true, false] {
            let images = global.filter { $0.isHighResolution == highResolution }.flatMap(\.imageFiles)
            guard !images.isEmpty else { continue }
            let size = calculateGlobalBatchSize(imageCount: images.count, threadCount: effectiveThreadCount,
                                                baseBatchSize: effectiveBatchSize)
            append(images, size: size, priority: highResolution ? .medium : .normal)
        }
        return tasks
    }

    /// Split array into batches
    func splitIntoBatches<T>(_ items: [T], batchSize: Int) -> [[T]] {
        guard batchSize > 0, !items.isEmpty else {
            #if DEBUG
            logger.logDebug("Invalid batch parameters: batchSize=\(batchSize), itemCount=\(items.count)", source: "BatchTaskOrganizer")
            #endif
            return []
        }
        
        let batches = stride(from: 0, to: items.count, by: batchSize).map {
            Array(items[$0 ..< min($0 + batchSize, items.count)])
        }
        
        #if DEBUG
        logger.logDebug("Split \(items.count) items into \(batches.count) batches of size \(batchSize)", source: "BatchTaskOrganizer")
        #endif
        
        return batches
    }
    
    // MARK: - Private Methods
    
    /// Calculate optimized batch size for isolated directories with work-stealing
    private func calculateIsolatedBatchSize(
        imageCount: Int,
        threadCount: Int,
        isAuto: Bool,
        defaultSize: Int
    ) -> Int {
        guard isAuto else {
            #if DEBUG
            logger.logDebug("Manual batch size for isolated: \(defaultSize)", source: "BatchTaskOrganizer")
            #endif
            return max(1, defaultSize)
        }
        
        let safeThreadCount = max(1, threadCount)
        let safeImageCount = max(0, imageCount)
        
        guard safeImageCount > 0 else {
            #if DEBUG
            logger.logDebug("Image count is zero, returning batch size 1", source: "BatchTaskOrganizer")
            #endif
            return 1
        }
        
        // Smaller batches let idle workers take pages from a large book.
        let targetBatchSize = 30
        let idealBatches = max(safeThreadCount, Int(ceil(Double(safeImageCount) / Double(targetBatchSize))))
        
        let calculatedSize = max(1, min(
            Constants.maxBatchSize,
            Int(ceil(Double(safeImageCount) / Double(idealBatches)))
        ))
        
        #if DEBUG
        logger.logDebug("Isolated batch size calculation: \(safeImageCount) images, \(safeThreadCount) threads -> \(calculatedSize) batch size", source: "BatchTaskOrganizer")
        #endif
        
        return calculatedSize
    }

    /// Calculate batch size for global processing
    private func calculateGlobalBatchSize(
        imageCount: Int,
        threadCount: Int,
        baseBatchSize: Int
    ) -> Int {
        let idealBatches = Int(ceil(Double(imageCount) / Double(baseBatchSize)))
        let adjustedBatches = roundUpToNearestMultiple(
            value: idealBatches,
            multiple: threadCount
        )
        
        let calculatedSize = max(1, min(
            Constants.maxBatchSize,
            Int(ceil(Double(imageCount) / Double(adjustedBatches)))
        ))
        
        #if DEBUG
        logger.logDebug("Global batch size calculation: \(imageCount) images, \(threadCount) threads, base=\(baseBatchSize) -> \(calculatedSize)", source: "BatchTaskOrganizer")
        #endif
        
        return calculatedSize
    }
    
    /// Round up to nearest multiple
    private func roundUpToNearestMultiple(value: Int, multiple: Int) -> Int {
        guard multiple > 0 else {
            #if DEBUG
            logger.logDebug("Invalid multiple value: \(multiple), returning original value \(value)", source: "BatchTaskOrganizer")
            #endif
            return value
        }
        
        let remainder = value % multiple
        let result = remainder == 0 ? value : value + (multiple - remainder)
        
        #if DEBUG
        if result != value {
            logger.logDebug("Rounded \(value) up to nearest multiple of \(multiple): \(result)", source: "BatchTaskOrganizer")
        }
        #endif
        
        return result
    }
    
    /// Compute the set of base names that appear more than once across the given files
    /// Used at directory level so the result is stable regardless of how files are split into batches
    private func computeDuplicateBaseNames(from imageFiles: [URL]) -> Set<String> {
        var counts: [String: Int] = [:]
        for url in imageFiles {
            let base = url.deletingPathExtension().path.lowercased()
            counts[base, default: 0] += 1
        }
        return Set(counts.compactMap { $0.value > 1 ? $0.key : nil })
    }
}
