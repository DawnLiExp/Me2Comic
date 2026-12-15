//
//  ProcessingError.swift
//  Me2Comic
//
//  Created by Me2 on 2025/9/4.
//

import Foundation

/// Unified error type for all processing operations
enum ProcessingError: Error, Sendable {
    case workerMissing
    case workerUnavailable(String)

    // MARK: - File System Errors
    
    /// Failed to create directory
    case directoryCreationFailed(path: String, underlyingError: Error)
    /// Failed to read directory contents
    case directoryReadFailed(path: String, underlyingError: Error)
    case directoryConflict(path: String)
    /// File not found at specified path
    case fileNotFound(path: String)
    /// Failed to access file properties
    case filePropertiesUnavailable(path: String)
    
    // MARK: - Image Processing Errors
    
    /// Failed to read image dimensions
    case imageDimensionsUnavailable(path: String)
    /// Failed to create image source
    case imageSourceCreationFailed(path: String)
    
    // MARK: - Validation Errors
    
    /// Parameter validation failed
    case invalidParameter(parameter: String, reason: String)
    /// No images found for processing
    case noImagesFound(directory: String)
    /// Processing was cancelled by user
    case processingCancelled
}

// MARK: - LocalizedError Conformance

extension ProcessingError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .workerMissing:
            return String(localized: "WorkerMissing")
        case .workerUnavailable(let details):
            return String(format: String(localized: "WorkerUnavailable"), details)

        case .directoryCreationFailed(let path, let underlyingError):
            return String(format: String(localized: "CannotCreateOutputDir"), path) + " (" + underlyingError.localizedDescription + ")"
            
        case .directoryReadFailed(let path, let underlyingError):
            return String(format: String(localized: "ErrorReadingDirectory"), path) + ": " + underlyingError.localizedDescription

        case .directoryConflict(let path):
            return String(format: String(localized: "OutputDirectoryConflict"), path)
            
        case .fileNotFound(let path):
            return String(format: String(localized: "ErrorScanningDirectory"), path) + " (" + String(localized: "FileNotFound") + ")"
            
        case .filePropertiesUnavailable(let path):
            return String(format: String(localized: "ErrorScanningDirectory"), path) + " (" + String(localized: "CannotReadFileProperties") + ")"
            
        case .imageDimensionsUnavailable(let path),
             .imageSourceCreationFailed(let path):
            return String(format: String(localized: "ErrorScanningDirectory"), path) + " (" + String(localized: "InvalidImageFormat") + ")"
            
        case .invalidParameter(let parameter, let reason):
            return "\(parameter): \(reason)"
            
        case .noImagesFound(let directory):
            return String(format: String(localized: "NoImagesInDir"), directory)
            
        case .processingCancelled:
            return String(localized: "ProcessingStopped")
        }
    }
}

extension ImageFailure: LocalizedError {
    var errorDescription: String? {
        let message: String
        switch stage {
        case .read: message = String(localized: "ImageReadFailed")
        case .crop: message = String(localized: "ImageCropFailed")
        case .resize: message = String(localized: "ImageResizeFailed")
        case .grayscale: message = String(localized: "ImageGrayscaleFailed")
        case .sharpen: message = String(localized: "ImageSharpenFailed")
        case .write: message = String(localized: "ImageWriteFailed")
        case .commit: message = String(localized: "ImageCommitFailed")
        case .worker: message = String(localized: "WorkerInterrupted")
        case .inputConflict: message = String(localized: "ImageInputConflict")
        }
        return detail.isEmpty ? message : "\(message) (\(detail))"
    }
}
