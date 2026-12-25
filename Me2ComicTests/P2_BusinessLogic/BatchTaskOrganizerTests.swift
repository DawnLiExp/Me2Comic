//
//  BatchTaskOrganizerTests.swift
//  Me2ComicTests
//
//  P2 Business logic tests for BatchTaskOrganizer
//

import Testing
import Foundation
@testable import Me2Comic

@Suite("BatchTaskOrganizer 批任务组织边界测试")
@MainActor
struct BatchTaskOrganizerTests {

    private func book(_ name: String, _ count: Int, pixels: Double? = nil,
                      category: ProcessingCategory = .globalBatch, highResolution: Bool = false) -> DirectoryScanResult {
        let folder = URL(fileURLWithPath: "/books/\(name)", isDirectory: true)
        return DirectoryScanResult(directoryURL: folder,
                                   imageFiles: (0..<count).map { folder.appendingPathComponent("\($0).jpg") },
                                   category: category, isHighResolution: highResolution,
                                   medianSamplePixels: pixels, sampledDimensions: [:])
    }

    private func batches(_ books: [DirectoryScanResult], workers: Int = 6, manual: Int? = nil) -> [BatchTask] {
        let parameters = ProcessingParameters(
            widthThreshold: 3000, resizeHeight: 1648, quality: 92, threadCount: manual == nil ? 0 : workers,
            unsharpRadius: 0, unsharpSigma: 0, unsharpAmount: 0, unsharpThreshold: 0,
            batchSize: manual ?? 40, useGrayColorspace: false
        )
        let total = books.reduce(0) { $0 + $1.imageFiles.count }
        return BatchTaskOrganizer(logger: MockProcessingLogger()).prepareBatchTasks(
            scanResults: books, outputDir: URL(fileURLWithPath: "/out"), parameters: parameters,
            effectiveThreadCount: workers, effectiveBatchSize: manual ?? ((total + workers - 1) / workers)
        )
    }

    @Test("Auto 为不同尺寸的卷提供多轮领取，近似尺寸保留一轮")
    func globalRounds() {
        let a = book("A", 107, pixels: 2_000_000)
        let similar = book("B", 108, pixels: 2_100_000)
        let large = book("C", 108, pixels: 4_000_000)
        let uniform = batches([a, similar])
        #expect(uniform.map { $0.images.count } == [36, 36, 36, 36, 36, 35])
        let mixed = batches([a, large])
        #expect(mixed.count > uniform.count && mixed.count.isMultiple(of: 6))
        #expect(mixed.allSatisfy { (11...12).contains($0.images.count) })
        #expect(mixed.flatMap(\.images) == a.imageFiles + large.imageFiles)
        #expect(batches([a, large], manual: 40).map { $0.images.count } == [36, 36, 36, 36, 36, 35])
    }

    @Test("Auto 在小组内均摊余数且不生成空批，手动模式仍按原步长切分")
    func globalRemainder() {
        let a = book("A", 4, pixels: 2_000_000)
        let b = book("B", 6, pixels: 4_000_000)
        #expect(batches([a]).map { $0.images.count } == [1, 1, 1, 1])
        #expect(batches([a, b], workers: 4).map { $0.images.count } == [3, 3, 2, 2])
        #expect(batches([a, b], workers: 4, manual: 4).map { $0.images.count } == [3, 3, 3, 1])
    }

    @Test("独立卷的 Auto 批次按整轮分配，避免整批留给最后一个 Worker",
          arguments: [180, 181, 200, 360, 361])
    func isolatedRounds(count: Int) {
        let volume = book("A", count, category: .isolated)
        let tasks = batches([volume])
        #expect(tasks.flatMap(\.images) == volume.imageFiles)
        #expect(tasks.count.isMultiple(of: 6))
        let sizes = tasks.map { $0.images.count }
        #expect(sizes.allSatisfy { (1...30).contains($0) })
        #expect((sizes.max() ?? 0) - (sizes.min() ?? 0) <= 1)
    }

    @Test("独立卷互不拼批，手动模式保留指定批大小")
    func isolatedBooks() {
        let a = book("A", 7, category: .isolated)
        let b = book("B", 3, category: .isolated)
        let tasks = batches([a, b], workers: 4)
        #expect(tasks.map { $0.images.count } == [2, 2, 2, 1, 1, 1, 1])
        #expect(tasks.flatMap(\.images) == a.imageFiles + b.imageFiles)
        #expect(batches([a, b], workers: 4, manual: 5).map { $0.images.count } == [5, 2, 3])
    }

    @Test("混合卷按独立、高分辨率、普通顺序领取，各组独立判断尺寸差异")
    func mixedPriority() async {
        let normal = book("Normal", 120, pixels: 2_000_000)
        let high = book("High", 24, pixels: 7_000_000, highResolution: true)
        let split = book("Split", 3, category: .isolated, highResolution: true)
        let queue = TaskQueue(batches([normal, high, split]))
        var received: [BatchTask] = []
        while let task = await queue.next() {
            received.append(task)
        }
        #expect(received.flatMap(\.images) == split.imageFiles + high.imageFiles + normal.imageFiles)
        #expect(received.filter { $0.priority == .normal }.count == 6)
    }

    @Test("对空数组的拆分应安全返回空批次")
    func testSplitEmptyArray() {
        let logger = MockProcessingLogger()
        let organizer = BatchTaskOrganizer(logger: logger)
        
        let emptyUrls: [URL] = []
        let batches = organizer.splitIntoBatches(emptyUrls, batchSize: 3)
        
        #expect(batches.isEmpty)
    }

    @Test("非法 batchSize (0或负数) 应返回空批次进行防崩溃保护")
    func testSplitInvalidBatchSize() {
        let logger = MockProcessingLogger()
        let organizer = BatchTaskOrganizer(logger: logger)
        
        let urls = (0..<5).map { URL(fileURLWithPath: "/tmp/img\($0).jpg") }
        
        let batchesZero = organizer.splitIntoBatches(urls, batchSize: 0)
        #expect(batchesZero.isEmpty)
        
        let batchesNeg = organizer.splitIntoBatches(urls, batchSize: -1)
        #expect(batchesNeg.isEmpty)
    }

    @Test("数量超出导致部分切割 (例如10个每批3个，切出4批：3,3,3,1)")
    func testSplitPartialBoundaries() {
        let logger = MockProcessingLogger()
        let organizer = BatchTaskOrganizer(logger: logger)
        
        let urls = (0..<10).map { URL(fileURLWithPath: "/tmp/img\($0).jpg") }
        
        let batches = organizer.splitIntoBatches(urls, batchSize: 3)
        // 10 能够被拆分成 3, 3, 3, 1 -> 总共 4 批
        #expect(batches.count == 4)
        
        #expect(batches[0].count == 3)
        #expect(batches[1].count == 3)
        #expect(batches[2].count == 3)
        #expect(batches[3].count == 1)
        
        // 保证总元素完整不丢，顺序也没错
        let flatBatches = batches.flatMap { $0 }
        #expect(flatBatches == urls)
    }

    @Test("完美切割 (例如10个每批10个，或者10个每批5个，不能出现多余空批次)")
    func testSplitExactBoundaries() {
        let logger = MockProcessingLogger()
        let organizer = BatchTaskOrganizer(logger: logger)
        
        let urls = (0..<10).map { URL(fileURLWithPath: "/tmp/img\($0).jpg") }
        
        // 分成一批 10
        let batches10 = organizer.splitIntoBatches(urls, batchSize: 10)
        #expect(batches10.count == 1)
        #expect(batches10[0].count == 10)
        
        // 分成两批，每批 5
        let batches5 = organizer.splitIntoBatches(urls, batchSize: 5)
        #expect(batches5.count == 2)
        #expect(batches5[0].count == 5)
        #expect(batches5[1].count == 5)
    }

    @Test("溢出切割 (例如10个每批15个，安全容错为1批)")
    func testSplitOverflowBoundaries() {
        let logger = MockProcessingLogger()
        let organizer = BatchTaskOrganizer(logger: logger)
        
        let urls = (0..<10).map { URL(fileURLWithPath: "/tmp/img\($0).jpg") }
        
        let batches = organizer.splitIntoBatches(urls, batchSize: 15)
        #expect(batches.count == 1)
        #expect(batches[0].count == 10)
    }

    // MARK: - 重名文件预计算测试

    @Test("单目录同名文件(不同扩展名)：所有 batch 的 duplicateBaseNames 均应包含重名项")
    func testDuplicateBaseNamesPropagatedAcrossBatches() {
        let logger = MockProcessingLogger()
        let organizer = BatchTaskOrganizer(logger: logger)

        let images = [
            URL(fileURLWithPath: "/dir/cover.jpg"),
            URL(fileURLWithPath: "/dir/cover.png"),
            URL(fileURLWithPath: "/dir/cover.webp")
        ]
        let scanResult = DirectoryScanResult(
            directoryURL: URL(fileURLWithPath: "/dir"),
            imageFiles: images,
            category: .isolated,
            isHighResolution: false, medianSamplePixels: nil, sampledDimensions: [:]
        )
        // batchSize=1 强制每张独立一个 batch，模拟最极端的跨 batch 场景
        let params = ProcessingParameters(
            widthThreshold: 3000, resizeHeight: 1800, quality: 85,
            threadCount: 1,
            unsharpRadius: 0, unsharpSigma: 0, unsharpAmount: 0, unsharpThreshold: 0,
            batchSize: 1,
            useGrayColorspace: false
        )

        let tasks = organizer.prepareBatchTasks(
            scanResults: [scanResult],
            outputDir: URL(fileURLWithPath: "/output"),
            parameters: params,
            effectiveThreadCount: 1,
            effectiveBatchSize: 1
        )

        // 3 images × batchSize 1 → 3 tasks，每个 task 都应携带完整的目录级重名集合
        #expect(tasks.count == 3)
        for task in tasks {
            #expect(task.needsExtension(for: task.images[0]),
                    "每个 batch 的 duplicateBaseNames 必须包含 'cover'，不应因 batch 切分而丢失")
        }
    }

    @Test("无重名文件：duplicateBaseNames 应为空集合")
    func testNoDuplicatesWithUniqueNames() {
        let logger = MockProcessingLogger()
        let organizer = BatchTaskOrganizer(logger: logger)

        let images = [
            URL(fileURLWithPath: "/dir/img1.jpg"),
            URL(fileURLWithPath: "/dir/img2.png"),
            URL(fileURLWithPath: "/dir/img3.webp")
        ]
        let scanResult = DirectoryScanResult(
            directoryURL: URL(fileURLWithPath: "/dir"),
            imageFiles: images,
            category: .isolated,
            isHighResolution: false, medianSamplePixels: nil, sampledDimensions: [:]
        )
        let params = ProcessingParameters(
            widthThreshold: 3000, resizeHeight: 1800, quality: 85,
            threadCount: 1,
            unsharpRadius: 0, unsharpSigma: 0, unsharpAmount: 0, unsharpThreshold: 0,
            batchSize: 10,
            useGrayColorspace: false
        )

        let tasks = organizer.prepareBatchTasks(
            scanResults: [scanResult],
            outputDir: URL(fileURLWithPath: "/output"),
            parameters: params,
            effectiveThreadCount: 1,
            effectiveBatchSize: 10
        )

        #expect(tasks.count == 1)
        #expect(tasks[0].duplicateBaseNames.isEmpty)
    }

    @Test("大小写不敏感：cover.jpg 与 cover.JPG 应被识别为重名")
    func testDuplicateDetectionIsCaseInsensitive() {
        let logger = MockProcessingLogger()
        let organizer = BatchTaskOrganizer(logger: logger)

        let images = [
            URL(fileURLWithPath: "/dir/cover.jpg"),
            URL(fileURLWithPath: "/dir/cover.JPG")   // 大写扩展名 → 同 base name
        ]
        let scanResult = DirectoryScanResult(
            directoryURL: URL(fileURLWithPath: "/dir"),
            imageFiles: images,
            category: .isolated,
            isHighResolution: false, medianSamplePixels: nil, sampledDimensions: [:]
        )
        let params = ProcessingParameters(
            widthThreshold: 3000, resizeHeight: 1800, quality: 85,
            threadCount: 1,
            unsharpRadius: 0, unsharpSigma: 0, unsharpAmount: 0, unsharpThreshold: 0,
            batchSize: 10,
            useGrayColorspace: false
        )

        let tasks = organizer.prepareBatchTasks(
            scanResults: [scanResult],
            outputDir: URL(fileURLWithPath: "/output"),
            parameters: params,
            effectiveThreadCount: 1,
            effectiveBatchSize: 10
        )

        #expect(tasks.count == 1)
        #expect(tasks[0].needsExtension(for: images[0]))
    }
}
