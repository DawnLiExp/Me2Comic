//
//  DirectoryAnalyzer.swift
//  Me2Comic
//
//  目录扫描：子目录枚举、图片分类、采样检测
//  支持 Mode A（子目录模式）和 Mode B（根目录直含图片模式）
//

import Foundation

// MARK: - Image Directory Analyzer

struct DirectoryAnalysis: Sendable {
    // Protect all selected books, including empty and unreadable directories.
    let inputs: [URL]
    var books: [DirectoryScanResult] = []
    var failures: [URL: ProcessingError] = [:]
}

/// Analyzes image directories for processing categorization
final class DirectoryAnalyzer: Sendable {
    // MARK: - Properties
    
    private let logHandler: @Sendable (String, LogLevel, String?) -> Void
    private let isProcessingCheck: @Sendable () async -> Bool
    
    // MARK: - Constants
    
    private enum Constants {
        static let supportedExtensions = Set(["jpg", "jpeg", "png", "webp", "bmp"])
        static let sampleSize = 5
        static let highResolutionThreshold = 3000 // Pixel threshold for high resolution detection
    }
    
    // MARK: - Initialization
    
    /// Initialize analyzer with logging and cancellation support
    /// - Parameters:
    ///   - logHandler: Closure for logging messages with level and source
    ///   - isProcessingCheck: Async closure to check if processing should continue
    init(
        logHandler: @escaping @Sendable (String, LogLevel, String?) -> Void,
        isProcessingCheck: @escaping @Sendable () async -> Bool
    ) {
        self.logHandler = logHandler
        self.isProcessingCheck = isProcessingCheck
    }
    
    /// Initialize analyzer with simple log handler (backward compatibility)
    convenience init(
        logHandler: @escaping @Sendable (String) -> Void,
        isProcessingCheck: @escaping @Sendable () async -> Bool
    ) {
        self.init(
            logHandler: { message, level, _ in
                if level.isUserVisible {
                    logHandler(message)
                }
            },
            isProcessingCheck: isProcessingCheck
        )
    }
    
    /// Direct images take precedence over first-level book directories.
    func analyzeAsync(inputDir: URL, widthThreshold: Int) async -> DirectoryAnalysis {
        do {
            let images = try imageFiles(in: inputDir)
            let directories = try FileManager.default.contentsOfDirectory(
                at: inputDir, includingPropertiesForKeys: [.isDirectoryKey]
            ).filter { try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true }

            if !images.isEmpty {
                logHandler(String(format: String(localized: "ModeBDetected"), images.count, inputDir.lastPathComponent),
                           .info, "DirectoryAnalyzer")
                if !directories.isEmpty {
                    logHandler(String(format: String(localized: "ModeBSubdirIgnored"), directories.count),
                               .warning, "DirectoryAnalyzer")
                }
                let book = await scan(inputDir, images: images, widthThreshold: widthThreshold)
                return DirectoryAnalysis(inputs: [inputDir], books: [book])
            }
            if directories.isEmpty {
                logHandler(String(localized: "NoSubdirectories"), .warning, "DirectoryAnalyzer")
            }
            return await analyzeBooks(directories, widthThreshold: widthThreshold)
        } catch {
            return DirectoryAnalysis(inputs: [inputDir], failures: [
                inputDir: .directoryReadFailed(path: inputDir.path, underlyingError: error)
            ])
        }
    }

    /// A failed listing must not look like an empty book or hide the other books.
    func analyzeBooks(_ directories: [URL], widthThreshold: Int) async -> DirectoryAnalysis {
        var result = DirectoryAnalysis(inputs: directories)
        for directory in directories {
            guard await isProcessingCheck() else { break }
            do {
                let images = try imageFiles(in: directory)
                guard !images.isEmpty else {
                    logHandler(ProcessingError.noImagesFound(directory: directory.lastPathComponent).localizedDescription,
                               .warning, "DirectoryAnalyzer")
                    continue
                }
                let book = await scan(directory, images: images, widthThreshold: widthThreshold)
                result.books.append(book)
            } catch {
                result.failures[directory] = .directoryReadFailed(path: directory.path, underlyingError: error)
            }
        }
        return result
    }

    private func imageFiles(in directory: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
        ).filter { file in
            guard Constants.supportedExtensions.contains(file.pathExtension.lowercased()) else { return false }
            return try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        }
    }

    private func scan(_ directory: URL, images: [URL], widthThreshold: Int) async -> DirectoryScanResult {
        let samplePaths = images.prefix(Constants.sampleSize).map(\.path)
        let dimensions = await ImageIOHelper.getBatchImageDimensionsAsync(
            imagePaths: samplePaths,
            asyncCancellationCheck: isProcessingCheck,
            logger: logHandler
        )
        let sizes = samplePaths.compactMap { dimensions[$0] }
        guard await isProcessingCheck(), sizes.count == samplePaths.count, !sizes.isEmpty else {
            return DirectoryScanResult(directoryURL: directory, imageFiles: images, category: .isolated,
                                       isHighResolution: false, medianSamplePixels: nil, sampledDimensions: dimensions)
        }

        let isolated = sizes.contains { $0.width >= widthThreshold }
        let highResolution = sizes.contains { max($0.width, $0.height) >= Constants.highResolutionThreshold }
        // A single wide cover should not determine the typical page size of a book.
        let areas = sizes.map { Double($0.width) * Double($0.height) }.sorted()
        let median = (areas[(areas.count - 1) / 2] + areas[areas.count / 2]) / 2
        #if DEBUG
        logHandler("\(directory.lastPathComponent): sampled \(sizes.count), isolated=\(isolated), highResolution=\(highResolution), medianPixels=\(median)",
                   .debug, "DirectoryAnalyzer")
        #endif
        return DirectoryScanResult(directoryURL: directory, imageFiles: images,
                                   category: isolated ? .isolated : .globalBatch,
                                   isHighResolution: highResolution, medianSamplePixels: median, sampledDimensions: dimensions)
    }
}
