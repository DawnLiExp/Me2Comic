import Darwin
import Foundation

struct ImagePlan: Sendable {
    let job: ImageJob
    let destinations: [URL]

    static func make(input: URL, dimensions: (width: Int, height: Int), directory: URL,
                     duplicate: Bool, parameters: ProcessingParameters,
                     paths: PathCollisionManager) async -> ImagePlan {
        let stem = input.deletingPathExtension().lastPathComponent
        let base = duplicate ? "\(stem)_\(input.pathExtension.lowercased())" : stem
        let basePath = directory.appendingPathComponent(base).path
        let width = dimensions.width
        let height = UInt(dimensions.height)
        let pages: [(suffix: String, crop: ImageOutput.Crop?)]
        if width >= parameters.widthThreshold && width >= 2 {
            let left = (width + 1) / 2
            pages = [
                ("-1.jpg", .init(width: UInt(width - left), height: height, x: left)),
                ("-2.jpg", .init(width: UInt(left), height: height, x: 0))
            ]
        } else {
            pages = [(".jpg", nil)]
        }

        let id = UUID()
        var destinations: [URL] = []
        var outputs: [ImageOutput] = []
        for page in pages {
            let path = await paths.generateUniquePath(basePath: basePath, suffix: page.suffix)
            destinations.append(URL(fileURLWithPath: path))
            let temp = directory.appendingPathComponent(".\(id)\(page.suffix)")
            outputs.append(ImageOutput(temporaryPath: temp.path, crop: page.crop))
        }

        let options = ImageJob.Options(
            height: UInt(parameters.resizeHeight), quality: UInt(parameters.quality),
            grayscale: parameters.useGrayColorspace, radius: parameters.unsharpRadius,
            sigma: parameters.unsharpSigma, amount: parameters.unsharpAmount,
            threshold: parameters.unsharpThreshold
        )
        return ImagePlan(job: ImageJob(id: id, inputPath: input.path, outputs: outputs, options: options),
                         destinations: destinations)
    }

    func discardStagedFiles() {
        for output in job.outputs { try? FileManager.default.removeItem(atPath: output.temporaryPath) }
    }

    // Cancellation is checked before entering this synchronous commit. Each rename
    // is atomic within its directory. Only the first page needs a rollback copy.
    func commit() throws {
        try Task.checkCancellation()
        let files = FileManager.default
        let first = destinations[0]
        let backup = first.deletingLastPathComponent().appendingPathComponent(".\(job.id).previous")
        let savingFirst = destinations.count == 2 && files.fileExists(atPath: first.path)
        if savingFirst {
            guard try first.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw CocoaError(.fileWriteFileExists)
            }
            try files.copyItem(at: first, to: backup)
        }

        var replacedFirst = false
        do {
            for (page, destination) in zip(job.outputs, destinations) {
                guard rename(page.temporaryPath, destination.path) == 0 else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                replacedFirst = true
            }
        } catch {
            if replacedFirst && savingFirst {
                guard rename(backup.path, first.path) == 0 else {
                    throw ImageFailure(stage: .commit, detail: "\(error.localizedDescription) (\(backup.path))")
                }
            } else if replacedFirst {
                try files.removeItem(at: first)
            } else if savingFirst {
                try files.removeItem(at: backup)
            }
            throw error
        }
        if savingFirst { try? files.removeItem(at: backup) }
    }
}
