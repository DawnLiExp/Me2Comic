import Foundation

@main
enum Worker {
    static func main() {
        guard let version = MCInitialize() else {
            FileHandle.standardError.write(Data("GraphicsMagick initialization failed\n".utf8))
            exit(EXIT_FAILURE)
        }
        let decoder = JSONDecoder()
        do {
            defer { MCShutdown() }
            try send(WorkerInfo(version: String(cString: version)))
            while let line = readLine() {
                let job = try decoder.decode(ImageJob.self, from: Data(line.utf8))
                let failure = autoreleasepool { process(job) }
                try send(ImageResult(id: job.id, failure: failure))
            }
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    private static func send(_ record: some Encodable) throws {
        var data = try JSONEncoder().encode(record)
        data.append(0x0A)
        try FileHandle.standardOutput.write(contentsOf: data)
    }

    private static func process(_ job: ImageJob) -> ImageFailure? {
        var message = [CChar](repeating: 0, count: 2048)
        func failure(_ stage: ImageFailure.Stage) -> ImageFailure {
            let detail = String(decoding: message.prefix(while: { $0 != 0 }).map(UInt8.init(bitPattern:)), as: UTF8.self)
            return ImageFailure(stage: stage, detail: detail)
        }

        var jpegComponents: UInt32 = 0
        guard let image = MCReadImage(job.inputPath, &jpegComponents, &message, message.count) else {
            return failure(.read)
        }
        defer { MCReleaseImage(image) }

        let p = job.options
        let options = MCOptions(height: p.height, quality: p.quality, jpegComponents: jpegComponents, grayscale: p.grayscale,
                                radius: p.radius, sigma: p.sigma, amount: p.amount, threshold: p.threshold)
        for (index, output) in job.outputs.enumerated() {
            let crop = output.crop.map { MCCrop(width: $0.width, height: $0.height, x: $0.x) } ?? MCCrop()
            let keepSource = index + 1 < job.outputs.count
            let result = MCRenderJPEG(image, keepSource, crop, options, output.temporaryPath, &message, message.count)
            switch result {
            case MCSuccess: continue
            case MCCropFailed: return failure(.crop)
            case MCResizeFailed: return failure(.resize)
            case MCGrayscaleFailed: return failure(.grayscale)
            case MCSharpenFailed: return failure(.sharpen)
            default: return failure(.write)
            }
        }
        return nil
    }
}
