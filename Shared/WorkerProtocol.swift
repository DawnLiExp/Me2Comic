import Foundation

// One UTF-8 JSON record per line. A worker announces its version before reading jobs.
struct WorkerInfo: Codable, Sendable {
    let version: String
}

struct ImageJob: Codable, Sendable {
    struct Options: Codable, Sendable {
        let height: UInt
        let quality: UInt
        let grayscale: Bool
        let radius: Double
        let sigma: Double
        let amount: Double
        let threshold: Double
    }

    let id: UUID
    let inputPath: String
    let outputs: [ImageOutput]
    let options: Options
}

struct ImageOutput: Codable, Sendable {
    struct Crop: Codable, Sendable, Equatable {
        let width: UInt
        let height: UInt
        let x: Int
    }

    let temporaryPath: String
    let crop: Crop?
}

struct ImageResult: Codable, Sendable {
    let id: UUID
    let failure: ImageFailure?
}

struct ImageFailure: Error, Codable, Sendable {
    enum Stage: String, Codable, Sendable {
        case read, crop, resize, grayscale, sharpen, write, commit, worker, inputConflict
    }

    let stage: Stage
    let detail: String
}
