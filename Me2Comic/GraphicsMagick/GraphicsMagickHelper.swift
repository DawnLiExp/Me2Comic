//
//  GraphicsMagickHelper.swift
//  Me2Comic
//
//  Created by Me2 on 2025/6/8.
//

import Foundation

/// `GraphicsMagickHelper` provides utility functions for interacting with the GraphicsMagick command-line tool.
class GraphicsMagickHelper {
    /// Prefer the app's own copy. Ordinary Xcode builds can still use a local installation.
    static func verifyGraphicsMagickAsync(
        in bundle: Bundle = .main,
        logger: (@Sendable (String, LogLevel, String?) -> Void)?
    ) async -> Result<String, ProcessingError> {
        do {
            try Task.checkCancellation()
            let knownPaths = ["/opt/homebrew/bin/gm", "/usr/local/bin/gm", "/usr/bin/gm"]
            let path: String
            if let embedded = bundle.url(forAuxiliaryExecutable: "gm") {
                path = embedded.path
            } else if let known = knownPaths.first(where: { FileManager.default.fileExists(atPath: $0) }) {
                path = known
            } else {
                var environment = ProcessInfo.processInfo.environment
                environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "")
                let result = try await runProbe(executable: "/usr/bin/which", arguments: ["gm"], environment: environment)
                let found = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
                guard result.status == 0, !found.isEmpty else { return .failure(.graphicsMagickNotFound) }
                path = found
            }
            let result = try await runProbe(executable: path, arguments: ["--version"])
            guard result.status == 0 else {
                return .failure(.graphicsMagickVerificationFailed(details: result.output))
            }
            logger?(result.output, .info, "GraphicsMagickHelper")
            return .success(path)
        } catch is CancellationError {
            return .failure(.processingCancelled)
        } catch {
            return .failure(.graphicsMagickVerificationFailed(details: error.localizedDescription))
        }
    }

    /// Detection children use the same cancellation and reap contract as conversion children.
    static func runProbe(executable: String, arguments: [String], environment: [String: String]? = nil) async throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let child = ManagedChildProcess(process: process)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try child.start()
            // Drain concurrently so even an unexpectedly verbose executable cannot fill the pipe.
            let output = Task.detached { pipe.fileHandleForReading.readDataToEndOfFile() }
            let status = await child.waitForExit()
            let data = await output.value
            try? pipe.fileHandleForReading.close()
            try Task.checkCancellation()
            return (status, String(decoding: data, as: UTF8.self))
        } onCancel: {
            child.cancel()
        }
    }

    /// Escapes a given file path for safe use within shell commands.
    /// This implementation uses single quotes for robust shell escaping.
    /// - Parameter path: The file path to escape.
    /// - Returns: The escaped file path, enclosed in single quotes.
    static func escapePathForShell(_ path: String) -> String {
        // Use single-quote wrapping and escape single quotes inside the path safely:
        // 'a'b'c' -> 'a'\''b'\''c'
        let escaped = path.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }

    /// Constructs a GraphicsMagick `convert` command string based on the provided parameters.
    ///   - cropParams: Optional cropping parameters (e.g., "100x100+0+0").
    ///   - resizeHeight: The target height for resizing.
    /// - Returns: A complete GraphicsMagick command string ready for execution.
    static func buildConvertCommand(
        inputPath: String,
        outputPath: String,
        cropParams: String?,
        resizeHeight: Int,
        quality: Int,
        unsharpRadius: Float,
        unsharpSigma: Float,
        unsharpAmount: Float,
        unsharpThreshold: Float,
        useGrayColorspace: Bool
    ) -> String {
        let escapedInputPath = escapePathForShell(inputPath)
        let escapedOutputPath = escapePathForShell(outputPath)

        var command = "convert \(escapedInputPath)"

        if let crop = cropParams {
            command += " -crop \(crop)"
        }

        command += " -resize x\(resizeHeight)"

        if useGrayColorspace {
            command += " -colorspace GRAY"
        }

        if unsharpAmount > 0 {
            command += " -unsharp \(unsharpRadius)x\(unsharpSigma)+\(unsharpAmount)+\(unsharpThreshold)"
        }

        command += " -quality \(quality) \(escapedOutputPath)"

        return command
    }
}
