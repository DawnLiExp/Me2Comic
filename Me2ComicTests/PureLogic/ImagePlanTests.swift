import Foundation
import Testing
@testable import Me2Comic

let workerParameters = ProcessingParameters(
    widthThreshold: 4, resizeHeight: 8, quality: 85, threadCount: 1,
    unsharpRadius: 1.5, unsharpSigma: 1, unsharpAmount: 0.7, unsharpThreshold: 0.02,
    batchSize: 1, useGrayColorspace: false
)

func temporaryBook() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("書 \(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

@Suite("输出命名和替换")
struct ImagePlanTests {
    private func plan(in dir: URL, width: Int = 5, duplicate: Bool = false,
                      paths: PathCollisionManager = PathCollisionManager()) async -> ImagePlan {
        await ImagePlan.make(input: dir.appendingPathComponent("cover.PNG"), dimensions: (width, 8),
                             directory: dir, duplicate: duplicate, parameters: workerParameters, paths: paths)
    }

    @Test("阈值、右页优先和奇数宽分配")
    func pageGeometry() async {
        let dir = URL(fileURLWithPath: "/tmp/Book")
        let single = await plan(in: dir, width: 3, duplicate: true)
        #expect(single.destinations.map(\.lastPathComponent) == ["cover_png.jpg"])
        #expect(single.job.outputs.map(\.crop) == [nil])
        let even = await plan(in: dir, width: 4)
        #expect(even.job.outputs.map(\.crop) == [.init(width: 2, height: 8, x: 2), .init(width: 2, height: 8, x: 0)])
        let odd = await plan(in: dir)
        #expect(odd.destinations.map(\.lastPathComponent) == ["cover-1.jpg", "cover-2.jpg"])
        #expect(odd.job.outputs.map(\.crop) == [.init(width: 2, height: 8, x: 3), .init(width: 3, height: 8, x: 0)])
    }

    @Test("不同批次的单页与切图不会共用输出路径")
    func reserveAcrossBatches() async {
        let paths = PathCollisionManager()
        let dir = URL(fileURLWithPath: "/tmp/Book")
        let split = await plan(in: dir, paths: paths)
        let single = await ImagePlan.make(input: dir.appendingPathComponent("cover-1.BMP"), dimensions: (2, 8),
                                          directory: dir, duplicate: false, parameters: workerParameters, paths: paths)
        #expect(Set(split.destinations + single.destinations).count == 3)
    }

    @Test("第二页替换失败时恢复已有成品或撤回新建页", arguments: [true, false])
    func rollback(existing: Bool) async throws {
        let folder = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: folder) }
        let plan = await plan(in: folder)
        let old = Data("old".utf8)
        if existing { try old.write(to: plan.destinations[0]) }
        try FileManager.default.createDirectory(at: plan.destinations[1], withIntermediateDirectories: false)
        for output in plan.job.outputs {
            try Data("new".utf8).write(to: URL(fileURLWithPath: output.temporaryPath))
        }
        #expect(throws: (any Error).self) { try plan.commit() }
        plan.discardStagedFiles()
        if existing {
            #expect(try Data(contentsOf: plan.destinations[0]) == old)
        } else {
            #expect(!FileManager.default.fileExists(atPath: plan.destinations[0].path))
        }
        let contents = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(contents.count == (existing ? 2 : 1))
    }

    @Test("取消后清理暂存图片并保留旧成品")
    func cancelledBeforeCommit() async throws {
        let folder = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: folder) }
        let plan = await plan(in: folder)
        for (target, page) in zip(plan.destinations, plan.job.outputs) {
            try Data("old".utf8).write(to: target)
            try Data("new".utf8).write(to: URL(fileURLWithPath: page.temporaryPath))
        }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            defer { plan.discardStagedFiles() }
            try plan.commit()
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        for target in plan.destinations { #expect(try Data(contentsOf: target) == Data("old".utf8)) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
    }

    @Test("输出目录创建错误包含实际路径")
    func directoryCreationFailure() {
        let path = "/tmp/Book Folder"
        let error = ProcessingError.directoryCreationFailed(path: path, underlyingError: CocoaError(.fileWriteNoPermission))
        #expect(error.localizedDescription.contains(path))
        #expect(!error.localizedDescription.contains("%@"))
    }
}
