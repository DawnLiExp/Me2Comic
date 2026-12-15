import Foundation

private struct BookJob: Decodable {
    let id: String
    let input: String
    let output: String

    var directory: URL { URL(fileURLWithPath: input, isDirectory: true).standardizedFileURL }
    var root: URL { URL(fileURLWithPath: output, isDirectory: true).standardizedFileURL }
    var destination: URL { root.appendingPathComponent(directory.lastPathComponent, isDirectory: true) }
}

private struct BookResult: Encodable {
    let id: String
    let status: String
    let outputs: [String]
    let error: String?
}

private struct Event: Encodable {
    let event: String
    var id: String?
    var stage: String?
    var result: BookResult?
    var results: [BookResult]?
}

private final class ConsoleLogger: LoggingProtocol {
    func log(_ message: String, level: LogLevel, source: String?) {
        if level.isUserVisible { FileHandle.standardError.write(Data((message + "\n").utf8)) }
    }
}

private struct BookProgress {
    var remaining: Int
    var outputs: [URL] = []
    var error: String?

    mutating func record(_ input: URL, _ result: Result<[URL], ImageFailure>) {
        remaining -= 1
        switch result {
        case .success(let paths):
            outputs.append(contentsOf: paths)
        case .failure(let failure):
            let message = "\(input.lastPathComponent): \(failure.localizedDescription)"
            FileHandle.standardError.write(Data((message + "\n").utf8))
            if error == nil { error = message }
        }
    }

    func result(for id: String, stoppedBy reason: String?) -> BookResult {
        let files = outputs.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        var failure = error
        let cancelled = remaining > 0 && Task.isCancelled
        if remaining > 0 {
            failure = reason ?? "Processing stopped before the book was complete."
        } else if failure == nil {
            for file in files {
                if case .failure(let issue) = ImageIOHelper.getImageDimensions(imagePath: file.path) {
                    failure = issue.localizedDescription
                    break
                }
            }
        }
        return BookResult(id: id, status: cancelled ? "cancelled" : failure == nil ? "succeeded" : "failed",
                          outputs: files.map(\.path), error: failure)
    }
}

struct ComicRequest {
    private struct Payload: Decodable {
        let settings: ComicCLISettings
        let jobs: [BookJob]
    }

    private let parameters: ProcessingParameters
    private let jobs: [BookJob]

    static func load(path: String) throws -> Self {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let request = try JSONDecoder().decode(Payload.self, from: data)
        let parameters = try request.settings.validatedParameters()
        let jobs = request.jobs
        guard !jobs.isEmpty, jobs.allSatisfy({ !$0.id.isEmpty && !$0.input.isEmpty && !$0.output.isEmpty }),
              Set(jobs.map(\.id)).count == jobs.count else {
            throw CLIError("Provide one or more jobs with unique nonempty ids and nonempty paths.")
        }
        // Worker pools run one output root at a time. Check all inputs before the first pool writes.
        let inputs = Set(jobs.map { $0.directory.resolvingSymlinksInPath().path.lowercased() })
        let destinations = Set(jobs.map { $0.destination.resolvingSymlinksInPath().path.lowercased() })
        guard destinations.count == jobs.count, destinations.isDisjoint(with: inputs) else {
            throw CLIError("Each destination folder must be distinct and separate from all input folders.")
        }
        return Self(parameters: parameters, jobs: jobs)
    }

    @MainActor
    func run(worker: URL, token: ProcessingCancellationToken) async -> Int32 {
        var groups = Dictionary(grouping: jobs, by: \.root)
        var results: [String: BookResult] = [:]
        for job in jobs {
            if Task.isCancelled { break }
            guard let group = groups.removeValue(forKey: job.root) else { continue }
            for book in group {
                Me2ComicCLI.emit(Event(event: "job_started", id: book.id, stage: "processing"))
            }
            let logger = ConsoleLogger()
            let analyzer = DirectoryAnalyzer(logHandler: { logger.log($0, level: $1, source: $2) },
                                             isProcessingCheck: { await token.canContinue() })
            let analysis = await analyzer.analyzeBooks(group.map(\.directory), widthThreshold: parameters.widthThreshold)
            for error in analysis.failures.values {
                logger.log(error.localizedDescription, level: .error, source: "DirectoryAnalyzer")
            }
            let scans = analysis.books
            var progress = Dictionary(uniqueKeysWithValues: scans.map {
                ($0.directoryURL.lastPathComponent, BookProgress(remaining: $0.imageFiles.count))
            })
            var failure: String?
            do {
                try Task.checkCancellation()
                try await BatchImageProcessor.process(
                    scans, outputDir: job.root, parameters: parameters, executable: worker,
                    cancellationToken: token, logger: logger
                ) { input, result in
                    progress[input.deletingLastPathComponent().lastPathComponent]?.record(input, result)
                }
            } catch {
                failure = error.localizedDescription
            }
            for book in group {
                let result = progress[book.directory.lastPathComponent]?.result(for: book.id, stoppedBy: failure)
                    ?? BookResult(id: book.id, status: Task.isCancelled ? "cancelled" : "failed", outputs: [],
                                  error: analysis.failures[book.directory]?.localizedDescription ?? failure
                                      ?? ProcessingError.noImagesFound(directory: book.input).localizedDescription)
                results[book.id] = result
                Me2ComicCLI.emit(Event(event: "job_result", id: book.id, result: result))
            }
        }
        let ordered = jobs.map { results[$0.id] ?? BookResult(id: $0.id, status: "cancelled", outputs: [],
                                                            error: "Cancelled before starting") }
        Me2ComicCLI.emit(Event(event: "summary", results: ordered))
        if Task.isCancelled { return 130 }
        return ordered.allSatisfy { $0.status == "succeeded" } ? 0 : 1
    }
}
