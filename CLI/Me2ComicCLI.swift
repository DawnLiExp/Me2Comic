import Foundation

struct CLIError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

@main
@MainActor
enum Me2ComicCLI {
    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        do {
            switch arguments {
            case [], ["--help"], ["-h"]:
                print("""
                me2comic-cli --version
                me2comic-cli settings
                me2comic-cli process --request request.json
                See docs/CLI.md for the JSON format.
                """)
            case ["--version"]:
                emit(["tool": "me2comic-cli", "protocolVersion": "1",
                      "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "development",
                      "build": String(localized: "BuildVersionDefault")])
            case ["settings"]:
                emit(try ComicCLISettings.load())
            default:
                guard arguments.count == 3, arguments[0] == "process", arguments[1] == "--request" else {
                    throw CLIError("Usage: me2comic-cli process --request request.json")
                }
                let request = try ComicRequest.load(path: arguments[2])
                guard let worker = Bundle.main.url(forAuxiliaryExecutable: "Me2ComicWorker") else {
                    emit(["event": "error", "error": ProcessingError.workerMissing.localizedDescription])
                    exit(1)
                }
                exit(await process(request, worker: worker))
            }
        } catch {
            emit(["event": "error", "error": error.localizedDescription])
            exit(2)
        }
    }

    private static func process(_ request: ComicRequest, worker: URL) async -> Int32 {
        let token = ProcessingCancellationToken()
        let task = Task { await request.run(worker: worker, token: token) }
        let signals = [SIGINT, SIGTERM].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { @Sendable in
                task.cancel()
                // Image dimension reads run in detached tasks and also need the token.
                Task { await token.cancel() }
            }
            source.resume()
            return source
        }
        let code = await task.value
        for source in signals { source.cancel() }
        return code
    }

    static func emit(_ message: some Encodable) {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            var data = try encoder.encode(message)
            data.append(0x0A)
            try FileHandle.standardOutput.write(contentsOf: data)
        } catch {
            FileHandle.standardError.write(Data("Cannot write CLI result: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}
