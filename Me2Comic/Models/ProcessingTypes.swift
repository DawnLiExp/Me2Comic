//
//  ProcessingTypes.swift
//  Me2Comic
//
//  Created by Me2 on 2025/8/29.
//

import Foundation

// MARK: - Processing Parameters

/// Configuration for image processing
struct ProcessingParameters: Codable, Sendable {
    let widthThreshold: Int
    let resizeHeight: Int
    let quality: Int
    let threadCount: Int // Concurrent threads (0=auto, 1-physical CPU cores)
    let unsharpRadius: Double
    let unsharpSigma: Double
    let unsharpAmount: Double
    let unsharpThreshold: Double
    let batchSize: Int // Images per batch (1-1000)
    let useGrayColorspace: Bool
}

// MARK: - Processing Category

/// Processing category for directories
enum ProcessingCategory {
    case globalBatch // Images not requiring cropping
    case isolated // Images requiring cropping or unclear classification
}

// MARK: - Directory Scan Result

typealias ImageDimensionsByPath = [String: (width: Int, height: Int)]

/// Result of directory scan
struct DirectoryScanResult {
    let directoryURL: URL
    let imageFiles: [URL]
    let category: ProcessingCategory
    let isHighResolution: Bool // High resolution images detected in sampling
    let medianSamplePixels: Double?
    let sampledDimensions: ImageDimensionsByPath
}
