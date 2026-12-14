import Foundation

struct ComicCLISettings: Codable {
    let parameters: ProcessingParameters
    let outputDirectory: String?

    @MainActor
    static func load() throws -> Self {
        let defaults = UserDefaults.standard
        let store = AppSettingsStore(defaults: defaults, loadSavedDirectories: false)
        // Only validate the processing parameters. Directories come from each job.
        store.inputDirectory = URL(fileURLWithPath: "/", isDirectory: true)
        store.outputDirectory = store.inputDirectory
        return try Self(parameters: store.buildParameters(),
                        outputDirectory: defaults.url(forKey: AppSettingsStore.Keys.lastOutputDirectory)?.path ?? "")
    }

    func validatedParameters() throws -> ProcessingParameters {
        let p = parameters
        guard (0...SystemInfoHelper.getMaxThreadCount()).contains(p.threadCount) else {
            throw CLIError("threadCount is outside this machine's supported range.")
        }
        let root = URL(fileURLWithPath: "/", isDirectory: true)
        return try ProcessingParametersValidator.validateAndCreateParameters(
            inputDirectory: root, outputDirectory: root,
            widthThreshold: String(p.widthThreshold), resizeHeight: String(p.resizeHeight), quality: String(p.quality),
            threadCount: p.threadCount, unsharpRadius: String(p.unsharpRadius), unsharpSigma: String(p.unsharpSigma),
            unsharpAmount: String(p.unsharpAmount), unsharpThreshold: String(p.unsharpThreshold),
            batchSize: String(p.batchSize), useGrayColorspace: p.useGrayColorspace, enableUnsharp: p.unsharpAmount != 0
        )
    }
}
