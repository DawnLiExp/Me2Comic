//
//  ProcessingLogger.swift
//  Me2Comic
//
//  日志系统：日志的唯一真实来源(SSOT)、异步流管理、格式化输出
//

import Foundation
import Observation

// MARK: - Log Level Definition

/// Log levels for different types of messages
enum LogLevel: Int, CaseIterable, Sendable {
    case debug = 0
    case info = 1
    case success = 2
    case warning = 3
    case error = 4
    
    var prefix: String {
        switch self {
        case .debug: return "[DEBUG]"
        case .info: return "[INFO]"
        case .success: return "[SUCCESS]"
        case .warning: return "[WARN]"
        case .error: return "[ERROR]"
        }
    }
    
    var isUserVisible: Bool {
        switch self {
        case .debug: return false
        case .info, .success, .warning, .error: return true
        }
    }
}

// MARK: - Log Entry

/// Single log entry with metadata
struct LogEntry: Sendable {
    let message: String
    let level: LogLevel
    let timestamp: Date
    let source: String?
    
    init(message: String, level: LogLevel, source: String? = nil) {
        self.message = message
        self.level = level
        self.timestamp = Date()
        self.source = source
    }
    
    /// Format for display in UI
    var displayMessage: String {
        return message
    }
    
    /// Format for debug output
    var debugMessage: String {
        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "HH:mm:ss.SSS"
        let timeString = timeFormatter.string(from: timestamp)
        
        if let source {
            return "\(timeString) \(level.prefix) [\(source)] \(message)"
        } else {
            return "\(timeString) \(level.prefix) \(message)"
        }
    }
}

// MARK: - Logging Protocol

/// Protocol for unified logging interface.
/// Only `log(_:level:source:)` must be implemented; all convenience methods have defaults.
protocol LoggingProtocol: AnyObject, Sendable {
    /// Core logging method — the single required implementation point.
    func log(_ message: String, level: LogLevel, source: String?)
}

// MARK: - LoggingProtocol Default Implementations

extension LoggingProtocol {
    func appendLog(_ message: String) {
        log(message, level: .info, source: nil)
    }

    func logDebug(_ message: String, source: String? = nil) {
        #if DEBUG
        log(message, level: .debug, source: source)
        #endif
    }

    func logWarning(_ message: String, source: String? = nil) {
        log(message, level: .warning, source: source)
    }

    func logError(_ message: String, source: String? = nil) {
        log(message, level: .error, source: source)
    }

    func logSuccess(_ message: String, source: String? = nil) {
        log(message, level: .success, source: source)
    }
}

// MARK: - Processing Logger

/// Manages asynchronous logging with level-based filtering and unified interface
@MainActor
@Observable
final class ProcessingLogger: LoggingProtocol {
    // MARK: - Properties
    
    var logMessages: [LogEntry] = []
    private let logContinuation: AsyncStream<LogEntry>.Continuation
    #if DEBUG
    private let debugLogContinuation: AsyncStream<LogEntry>.Continuation
    #endif
    private static let maxLogMessages = 100

    init() {
        let (uiStream, uiContinuation) = AsyncStream<LogEntry>.makeStream()
        logContinuation = uiContinuation
        #if DEBUG
        let (debugStream, debugContinuation) = AsyncStream<LogEntry>.makeStream()
        debugLogContinuation = debugContinuation
        Task {
            for await entry in debugStream { print(entry.debugMessage) }
        }
        #endif

        // Only retain the logger while delivering an entry, never while waiting.
        Task { [weak self] in
            for await entry in uiStream where entry.level.isUserVisible {
                guard let self else { break }
                logMessages.append(entry)
                if logMessages.count > Self.maxLogMessages {
                    logMessages.removeFirst(logMessages.count - Self.maxLogMessages)
                }
            }
        }
    }

    deinit {
        logContinuation.finish()
        #if DEBUG
        debugLogContinuation.finish()
        #endif
    }

    nonisolated func log(_ message: String, level: LogLevel = .info, source: String? = nil) {
        let entry = LogEntry(message: message, level: level, source: source)
        logContinuation.yield(entry)
        #if DEBUG
        debugLogContinuation.yield(entry)
        #endif
    }

    /// Append single log message (legacy compatibility)
    func appendLog(_ message: String) {
        log(message, level: .info)
    }
    
    /// Append multiple log messages synchronously
    func appendLogsBatch(_ messages: [String]) {
        messages.forEach { log($0, level: .info) }
    }
    
    /// Debug logging (only visible in debug builds)
    func logDebug(_ message: String, source: String? = nil) {
        #if DEBUG
        log(message, level: .debug, source: source)
        #endif
    }
    
    /// Warning logging
    func logWarning(_ message: String, source: String? = nil) {
        log(message, level: .warning, source: source)
    }
    
    /// Error logging
    func logError(_ message: String, source: String? = nil) {
        log(message, level: .error, source: source)
    }
    
    /// Success logging
    func logSuccess(_ message: String, source: String? = nil) {
        log(message, level: .success, source: source)
    }

    /// Log processing start parameters
    func logStartParameters(_ parameters: ProcessingParameters) {
        let grayStatus = parameters.useGrayColorspace ? String(localized: "GrayEnabled") : String(localized: "GrayDisabled")
        
        if parameters.unsharpAmount > 0 {
            log(String(format: String(localized: "StartProcessingWithUnsharp"),
                       parameters.widthThreshold,
                       parameters.resizeHeight,
                       parameters.quality,
                       parameters.threadCount,
                       parameters.unsharpRadius,
                       parameters.unsharpSigma,
                       parameters.unsharpAmount,
                       parameters.unsharpThreshold,
                       grayStatus), level: .info)
        } else {
            log(String(format: String(localized: "StartProcessingNoUnsharp"),
                       parameters.widthThreshold,
                       parameters.resizeHeight,
                       parameters.quality,
                       parameters.threadCount,
                       grayStatus), level: .info)
        }
    }
    
    /// Format processing time for display
    func formatProcessingTime(_ seconds: Int) -> String {
        if seconds < 60 {
            return String(format: String(localized: "ProcessingTimeSeconds"), seconds)
        } else {
            return String(format: String(localized: "ProcessingTimeMinutesSeconds"), seconds / 60, seconds % 60)
        }
    }
}
