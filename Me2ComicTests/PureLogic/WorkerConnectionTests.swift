import Foundation
import ImageIO
import Testing
@testable import Me2Comic

private actor DetectionGate {
    private var requests: [Int: CheckedContinuation<Result<EngineDescriptor, ProcessingError>, Never>] = [:]
    private var observers: [(Int, CheckedContinuation<Void, Never>)] = []
    private(set) var calls = 0

    func detect() async -> Result<EngineDescriptor, ProcessingError> {
        calls += 1
        let index = calls
        return await withCheckedContinuation { continuation in
            requests[index] = continuation
            let ready = observers.filter { $0.0 <= calls }
            observers.removeAll { $0.0 <= calls }
            for item in ready { item.1.resume() }
        }
    }
    func waitForCalls(_ count: Int) async {
        if calls >= count { return }
        await withCheckedContinuation { observers.append((count, $0)) }
    }
    func finish(_ index: Int, result: Result<EngineDescriptor, ProcessingError>) {
        requests.removeValue(forKey: index)?.resume(returning: result)
    }
}

@Suite("内置引擎检测状态")
@MainActor
struct EngineStatusTests {
    @Test("仅创建处理器不会启动引擎检测")
    func initializationDoesNotProbe() async {
        let processor = ImageProcessor(stateManager: ProcessingStateManager(), logger: ProcessingLogger(), detector: {
            Issue.record("Unexpected engine probe during initialization")
            return .failure(.workerMissing)
        })
        await processor.waitForDetection()
    }

    @Test("重复检测合并，失败后可以重新检测")
    func retry() async {
        let gate = DetectionGate()
        let processor = ImageProcessor(stateManager: ProcessingStateManager(), logger: ProcessingLogger(), detector: { await gate.detect() })
        processor.checkEngine()
        await gate.waitForCalls(1)
        processor.checkEngine()
        #expect(processor.engineStatus.isChecking)
        #expect(await gate.calls == 1)
        await gate.finish(1, result: .failure(.workerMissing))
        await processor.waitForDetection()
        if case .failed = processor.engineStatus {} else { Issue.record("Expected failure") }
        processor.checkEngine()
        await gate.waitForCalls(2)
        await gate.finish(2, result: .success(EngineDescriptor(executable: URL(fileURLWithPath: "/fixture/worker"), version: "fixture")))
        await processor.waitForDetection()
        if case .ready(let engine) = processor.engineStatus { #expect(engine.executable.path == "/fixture/worker") }
        else { Issue.record("Expected ready") }
    }

    @Test("已取消检测的旧结果不会覆盖新请求")
    func obsoleteResult() async {
        let gate = DetectionGate()
        let processor = ImageProcessor(stateManager: ProcessingStateManager(), logger: ProcessingLogger(), detector: { await gate.detect() })
        processor.checkEngine()
        await gate.waitForCalls(1)
        let previous = processor.cancelDetection()
        processor.checkEngine()
        await gate.waitForCalls(2)
        await gate.finish(2, result: .success(EngineDescriptor(executable: URL(fileURLWithPath: "/new/worker"), version: "fixture")))
        await processor.waitForDetection()
        await gate.finish(1, result: .failure(.workerMissing))
        // The old callback must pass its request identity check before any state write.
        await previous?.value
        if case .ready(let engine) = processor.engineStatus { #expect(engine.executable.path == "/new/worker") }
        else { Issue.record("Obsolete request overwrote current state") }
    }
}

// A lossless 4x2 spread: two blue columns followed by two red columns.
func writeSpread(_ url: URL) throws {
    let data = try #require(Data(base64Encoded: "UklGRh4AAABXRUJQVlA4TBIAAAAvA0AAAA8Q87//8x8OyhDR/wA="))
    try data.write(to: url)
}

@Suite("内置 Worker 集成", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct WorkerConnectionTests {
    private func run(_ images: [URL], output: URL, executable: URL, singleBatch: Bool = false) async throws -> ProcessingStateManager {
        let groups = singleBatch ? [images] : images.map { [$0] }
        let batches = groups.map { BatchTask(images: $0, outputDir: output, priority: .high, duplicateBaseNames: []) }
        let state = ProcessingStateManager()
        state.startProcessing()
        state.setTotalImages(images.count)
        let processor = BatchImageProcessor(executable: executable, parameters: workerParameters,
                                            cancellationToken: ProcessingCancellationToken(), logger: nil)
        try await processor.run(batches, concurrency: 1, onResult: state.record)
        return state
    }

    @Test("组件缺失时不能借用本机其它程序")
    func noFallback() async throws {
        let root = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Empty.app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"),
                                                withIntermediateDirectories: true)
        let bundle = try #require(Bundle(url: app))
        if case .failure(.workerMissing) = await EngineDescriptor.probe(in: bundle) { return }
        Issue.record("Empty app must fail its probe")
    }

    @Test("不可读的卷单独汇报，可读卷继续，空目录不计失败", arguments: [true, false])
    func unreadableBook(withValidBook: Bool) async throws {
        let files = FileManager.default
        let root = try temporaryBook()
        defer { try? files.removeItem(at: root) }
        let input = root.appendingPathComponent("books")
        let denied = input.appendingPathComponent("denied")
        let output = root.appendingPathComponent("out")
        for dir in [denied, input.appendingPathComponent("empty")] {
            try files.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try writeSpread(denied.appendingPathComponent("lost.webp"))
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: denied.path)
        defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: denied.path) }
        if withValidBook {
            let valid = input.appendingPathComponent("valid")
            try files.createDirectory(at: valid, withIntermediateDirectories: true)
            try writeSpread(valid.appendingPathComponent("ok.webp"))
        }
        let state = ProcessingStateManager()
        let (events, completion) = AsyncStream<ProcessingSummary>.makeStream()
        let processor = ImageProcessor(stateManager: state, logger: ProcessingLogger(),
                                       notify: { summary, _ in completion.yield(summary) })
        processor.checkEngine()
        await processor.waitForDetection()
        processor.processImages(inputDir: input, outputDir: output, parameters: workerParameters)
        var iterator = events.makeAsyncIterator()
        let summary = try #require(await iterator.next())
        #expect(summary.unreadableDirectories == 1)
        #expect(summary.success == (withValidBook ? 1 : 0))
        #expect(summary.failed == 0)
        #expect(state.totalImagesToProcess == summary.success)
        #expect(files.fileExists(atPath: output.appendingPathComponent("valid/ok-1.jpg").path) == withValidBook)
        #expect(!files.fileExists(atPath: output.appendingPathComponent("denied").path))
    }

    @Test("读取根目录失败与取消扫描有不同结果")
    func rootScanFailure() async throws {
        let root = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: root) }
        let missing = root.appendingPathComponent("missing")
        let scanner = DirectoryAnalyzer(logHandler: { _ in }, isProcessingCheck: { true })
        let result = await scanner.analyzeAsync(inputDir: missing, widthThreshold: 3000)
        #expect(result.books.isEmpty)
        #expect(result.failures[missing]?.localizedDescription.contains("missing") == true)
        let stopped = DirectoryAnalyzer(logHandler: { _ in }, isProcessingCheck: { false })
        let cancelled = await stopped.analyzeBooks([missing], widthThreshold: 3000)
        #expect(cancelled.books.isEmpty && cancelled.failures.isEmpty)
    }

    @Test("跨批处理特殊路径，逐图统计失败，双页重跑替换")
    func mixedResults() async throws {
        let root = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: root) }
        let output = root.appendingPathComponent("out")
        let pages = output.appendingPathComponent(root.lastPathComponent)
        try FileManager.default.createDirectory(at: pages, withIntermediateDirectories: true)
        let first = root.appendingPathComponent("章 'a' [1] %d\n\"b\".webp")
        let bad = root.appendingPathComponent("bad.jpg")
        let last = root.appendingPathComponent("last.webp")
        try writeSpread(first)
        try Data("bad".utf8).write(to: bad)
        try writeSpread(last)
        let engine = try await EngineDescriptor.probe().get()
        #expect(engine.version.contains("GraphicsMagick"))
        #expect(engine.executable.deletingLastPathComponent().path == Bundle.main.executableURL?.deletingLastPathComponent().path)
        let right = pages.appendingPathComponent("last-1.jpg")
        let left = pages.appendingPathComponent("last-2.jpg")
        try Data("previous".utf8).write(to: right)
        try Data("previous".utf8).write(to: left)
        let state = try await run([first, bad, last], output: output, executable: engine.executable)
        #expect(state.successCount == 2)
        #expect(state.failedCount == 1)
        #expect(state.failureDetails.first?.0 == bad)
        #expect(state.processingProgress == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: pages.path).count == 4)
        for (page, red) in [(right, true), (left, false)] {
            let source = try #require(CGImageSourceCreateWithURL(page as CFURL, nil))
            #expect(CGImageSourceGetType(source) as String? == "public.jpeg")
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(image.width == 8 && image.height == 8)
            let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let pixel = try #require(context.data).assumingMemoryBound(to: UInt8.self)
            #expect((pixel[0] > pixel[2]) == red)
        }
    }

    @Test("单卷和多卷均在写入前拒绝成品混入原稿", arguments: [false, true])
    func overlappingBookDirectory(multiple: Bool) async throws {
        let root = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: root) }
        let books = multiple ? ["A", "B"] : ["A"]
        for name in books {
            let book = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: book, withIntermediateDirectories: true)
            try writeSpread(book.appendingPathComponent("01.webp"))
        }
        let engine = try await EngineDescriptor.probe().get()
        let state = ProcessingStateManager()
        let processor = ImageProcessor(stateManager: state, logger: ProcessingLogger(),
            detector: { .success(engine) }, notify: { _, _ in Issue.record("Overlap reported completion") })
        processor.checkEngine()
        await processor.waitForDetection()
        processor.processImages(inputDir: multiple ? root : root.appendingPathComponent("A"),
                                outputDir: root, parameters: workerParameters)
        while processor.hasActiveWork { await Task.yield() }
        #expect(state.currentProcessedImages == 0 && !state.isProcessing)
        #expect(processor.engineStatus.engine != nil)
        for name in books {
            let files = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(name).path)
            #expect(files == ["01.webp"])
        }
    }

    @Test("输出不能覆盖同一目录内另一张输入原图")
    func preserveAllInputs() async throws {
        let root = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: root) }
        let spread = root.appendingPathComponent("p.webp")
        let original = root.appendingPathComponent("p-1.jpg")
        try writeSpread(spread)
        let bytes = Data("original".utf8)
        try bytes.write(to: original)
        let state = try await run([spread, original], output: root.deletingLastPathComponent(),
                                  executable: URL(fileURLWithPath: "/missing-worker"))
        #expect(state.successCount == 0 && state.failedCount == 2)
        #expect(state.failureDetails.first?.1.stage == .inputConflict)
        #expect(try Data(contentsOf: original) == bytes)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("p-2.jpg").path))
    }

    @Test("进程退出只影响当前图片，下一张启动新进程")
    func recovery() async throws {
        let root = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = try await EngineDescriptor.probe().get()
        let script = root.appendingPathComponent("fixture")
        let output = root.appendingPathComponent("results")
        try FileManager.default.createDirectory(at: output.appendingPathComponent(root.lastPathComponent),
                                                withIntermediateDirectories: true)
        let body = """
        #!/bin/sh
        if [ -e "$0.started" ]; then exec "\(engine.executable.path)"; fi
        touch "$0.started"
        echo '{"version":"fixture"}'
        read -r request
        echo "fixture-error" >&2
        exit 7
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let inputs = ["one.webp", "two.webp"].map { root.appendingPathComponent($0) }
        try inputs.forEach(writeSpread)
        let results = try await run(inputs, output: output, executable: script)
        #expect(results.failedCount == 1 && results.successCount == 1)
        #expect(results.failureDetails.first?.0 == inputs[0])
        #expect(results.failureDetails.first?.1.detail.contains("fixture-error") == true)
        #expect(results.failureDetails.first?.1.detail.hasPrefix(String(localized: "WorkerIncompleteResponse")) == true)
    }

    @Test("回执 ID 错误优先于清理信号，保留旧成品并重建连接")
    func wrongResponseID() async throws {
        let root = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = try await EngineDescriptor.probe().get()
        let script = root.appendingPathComponent("fixture")
        let output = root.appendingPathComponent("out")
        let folder = output.appendingPathComponent(root.lastPathComponent)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let body = """
        #!/bin/sh
        if [ -e "$0.started" ]; then exec "\(engine.executable.path)"; fi
        touch "$0.started"
        echo '{"version":"fixture"}'
        read -r request
        echo 'worker-detail' >&2
        echo '{"id":"00000000-0000-0000-0000-000000000000"}'
        exec /bin/sleep 10
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let inputs = ["one.webp", "two.webp"].map { root.appendingPathComponent($0) }
        try inputs.forEach(writeSpread)
        let old = folder.appendingPathComponent("one-1.jpg")
        try Data("before".utf8).write(to: old)
        let result = try await run(inputs, output: output, executable: script)
        let detail = try #require(result.failureDetails.first?.1.detail)
        #expect(detail.hasPrefix(String(localized: "WorkerResponseIDMismatch")))
        #expect(detail.contains("worker-detail"))
        #expect(result.failedCount == 1 && result.successCount == 1)
        #expect(try Data(contentsOf: old) == Data("before".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() ==
                ["one-1.jpg", "two-1.jpg", "two-2.jpg"])
    }

    @Test("无效握手保留解析原因和标准错误")
    func invalidHandshake() async throws {
        let root = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: root) }
        let script = root.appendingPathComponent("fixture")
        try "#!/bin/sh\necho 'fixture-error' >&2\necho invalid\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        do {
            let (worker, _) = try await WorkerConnection.start(at: script)
            _ = await worker.finish()
            Issue.record("Malformed handshake accepted")
        } catch {
            #expect(error.localizedDescription.hasPrefix(String(localized: "WorkerInvalidResponse")))
            #expect(error.localizedDescription.contains("fixture-error"))
        }
    }

    @Test("停止正在处理的窗口，等待子进程退出后可立即重开")
    func cancelThenRestart() async throws {
        let root = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: root) }
        let real = try await EngineDescriptor.probe().get()
        let script = root.appendingPathComponent("fixture")
        let marker = script.appendingPathExtension("pid")
        let output = root.appendingPathComponent("results")
        try writeSpread(root.appendingPathComponent("p.webp"))
        let body = """
        #!/bin/sh
        if [ -e "$0.pid" ]; then exec "\(real.executable.path)"; fi
        echo '{"version":"fixture"}'
        read -r request
        echo $$ > "$0.pid"
        exec /bin/sleep 30
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let state = ProcessingStateManager()
        let (events, completion) = AsyncStream<Int>.makeStream()
        let processor = ImageProcessor(stateManager: state, logger: ProcessingLogger(),
            detector: { .success(EngineDescriptor(executable: script, version: "fixture")) },
            notify: { summary, _ in completion.yield(summary.success) })
        processor.checkEngine()
        await processor.waitForDetection()
        processor.processImages(inputDir: root, outputDir: output, parameters: workerParameters)

        var pid: Int32?
        while pid == nil && processor.hasActiveWork {
            try await Task.sleep(for: .milliseconds(10))
            if let line = try? String(contentsOf: marker, encoding: .utf8) {
                pid = Int32(line.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        let workerPID = try #require(pid)
        processor.stopProcessing()
        await processor.cancelAndWait()
        #expect(kill(workerPID, 0) == -1 && errno == ESRCH)
        #expect(!processor.hasActiveWork && !state.isProcessing)
        #expect(state.currentProcessedImages == 0 && state.processingProgress == 0)
        processor.processImages(inputDir: root, outputDir: output, parameters: workerParameters)
        var iterator = events.makeAsyncIterator()
        #expect(await iterator.next() == 1)
        #expect(state.successCount == 1 && state.failedCount == 0)
    }

    @Test("全部失败仍汇总每个文件并报告零成功")
    func allFailed() async throws {
        let root = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["one.jpg", "two.png"] {
            try Data("corrupt".utf8).write(to: root.appendingPathComponent(name))
        }
        let state = ProcessingStateManager()
        let (events, completion) = AsyncStream<[Int]>.makeStream()
        let processor = ImageProcessor(stateManager: state, logger: ProcessingLogger(),
            notify: { summary, _ in completion.yield([summary.success, summary.failed]) })
        processor.checkEngine()
        await processor.waitForDetection()
        processor.processImages(inputDir: root, outputDir: root.appendingPathComponent("out"), parameters: workerParameters)
        var iterator = events.makeAsyncIterator()
        #expect(await iterator.next() == [0, 2])
        #expect(state.processingProgress == 1)
        #expect(Set(state.failureDetails.map { $0.0.lastPathComponent }) == ["one.jpg", "two.png"])
    }

    @Test("缩放到指定高度，只对宽度四舍五入", arguments: [
        (510, 768, 1648, 1094),     // 放大，原本高 1647
        (1411, 2048, 1648, 1135),  // 缩小，原本高 1647
        (1140, 1920, 1648, 979),   // 恰好 978.5
        (101, 200, 300, 152)       // 其他目标高度
    ])
    func resizeRounding(width: Int, height: Int, target: Int, expectedWidth: Int) async throws {
        let root = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("tall.png")
        let output = root.appendingPathComponent("scaled.jpg")
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        let destination = try #require(CGImageDestinationCreateWithURL(source as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))
        let executable = try #require(Bundle.main.url(forAuxiliaryExecutable: "Me2ComicWorker"))
        let (worker, _) = try await WorkerConnection.start(at: executable)
        let job = ImageJob(id: UUID(), inputPath: source.path, outputs: [.init(temporaryPath: output.path, crop: nil)],
                           options: .init(height: UInt(target), quality: 85, grayscale: true,
                                          radius: 0, sigma: 0, amount: 0, threshold: 0))
        let response = try? await worker.process(job)
        let exit = await worker.finish()
        #expect(exit.status == 0)
        #expect(try #require(response).failure == nil)
        let jpeg = try #require(CGImageSourceCreateWithURL(output as CFURL, nil))
        let page = try #require(CGImageSourceCreateImageAtIndex(jpeg, 0, nil))
        #expect(page.width == expectedWidth && page.height == target)
        #expect(page.colorSpace?.model == .monochrome)
    }

    enum JPEGContent { case gray, neutralRGB, colorPatch }

    private func writeJPEG(_ content: JPEGContent, to input: URL) throws {
        let rgb = content != .gray
        let space = rgb ? CGColorSpaceCreateDeviceRGB() : CGColorSpaceCreateDeviceGray()
        let layout: CGImageAlphaInfo = rgb ? .noneSkipLast : .none
        let bitmap = try #require(CGContext(data: nil, width: 83, height: 100, bitsPerComponent: 8,
            bytesPerRow: 0, space: space, bitmapInfo: layout.rawValue))
        bitmap.setFillColor(gray: 1, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: 83, height: 100))
        bitmap.setFillColor(gray: 0, alpha: 1)
        for i in stride(from: 0, to: 80, by: 5) {
            bitmap.fill(CGRect(x: i, y: i, width: 1, height: 20))
            bitmap.fill(CGRect(x: i, y: 98 - i, width: 7, height: 2))
        }
        if content == .colorPatch {
            bitmap.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            bitmap.fill(CGRect(x: 34, y: 42, width: 16, height: 16))
        }
        let destination = try #require(CGImageDestinationCreateWithURL(input as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(bitmap.makeImage()), nil)
        try #require(CGImageDestinationFinalize(destination))
    }

    @Test("缺少结束标记或截断的 JPEG 报读取失败，保留旧双页并继续同批后续图片")
    func truncatedJPEG() async throws {
        let root = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: root) }
        let good = root.appendingPathComponent("good.jpg")
        try writeJPEG(.gray, to: good)
        let jpeg = try Data(contentsOf: good)
        try #require(jpeg.suffix(2) == Data([0xff, 0xd9]))
        let output = root.appendingPathComponent("out")
        let pages = output.appendingPathComponent(root.lastPathComponent)
        try FileManager.default.createDirectory(at: pages, withIntermediateDirectories: true)

        var damaged: [URL] = []
        var previous: [URL] = []
        for (name, lost) in [("eoi", 2), ("ten", jpeg.count / 10), ("half", jpeg.count / 2)] {
            let file = root.appendingPathComponent("\(name).jpg")
            try jpeg.dropLast(lost).write(to: file)
            // Ensure the dimension preflight can pass this file through to the worker.
            _ = try ImageIOHelper.getImageDimensions(imagePath: file.path).get()
            damaged.append(file)
            for part in 1...2 {
                let page = pages.appendingPathComponent("\(name)-\(part).jpg")
                try Data(page.lastPathComponent.utf8).write(to: page)
                previous.append(page)
            }
        }
        let executable = try #require(Bundle.main.url(forAuxiliaryExecutable: "Me2ComicWorker"))
        let state = try await run(damaged + [good], output: output, executable: executable, singleBatch: true)
        #expect(state.failedCount == 3 && state.successCount == 1)
        #expect(state.failureDetails.map { $0.0 } == damaged)
        #expect(state.failureDetails.allSatisfy { $0.1.stage == .read })
        for page in previous {
            #expect(try Data(contentsOf: page) == Data(page.lastPathComponent.utf8))
        }
        for part in 1...2 {
            #expect(FileManager.default.fileExists(atPath: pages.appendingPathComponent("good-\(part).jpg").path))
        }
    }

    @Test("JPEG 缩放保留灰度或 RGB 通道、细线与局部颜色", arguments: [
        (JPEGContent.gray, 66, 55), (.gray, 103, 85),
        (.neutralRGB, 66, 55), (.neutralRGB, 103, 85), (.colorPatch, 66, 55)
    ])
    func resizeJPEG(content: JPEGContent, target: Int, expectedWidth: Int) async throws {
        let root = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("lines.jpg")
        let output = root.appendingPathComponent("scaled.jpg")
        let reference = root.appendingPathComponent("reference.jpg")
        try writeJPEG(content, to: input)
        let rgb = content != .gray
        let space = rgb ? CGColorSpaceCreateDeviceRGB() : CGColorSpaceCreateDeviceGray()

        let executable = try #require(Bundle.main.url(forAuxiliaryExecutable: "Me2ComicWorker"))
        let (worker, _) = try await WorkerConnection.start(at: executable)
        // A full-page crop keeps the same pixels but uses the original GM resize path.
        let requests: [(URL, ImageOutput.Crop?)] = [(output, nil), (reference, .init(width: 83, height: 100, x: 0))]
        for (url, crop) in requests {
            let job = ImageJob(id: UUID(), inputPath: input.path, outputs: [.init(temporaryPath: url.path, crop: crop)],
                               options: .init(height: UInt(target), quality: 92, grayscale: false,
                                              radius: 0, sigma: 0, amount: 0, threshold: 0))
            let result = try? await worker.process(job)
            #expect(result != nil && result?.failure == nil)
        }
        let exit = await worker.finish()
        #expect(exit.status == 0)

        func pixels(_ url: URL) throws -> [UInt8] {
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(image.width == expectedWidth && image.height == target)
            #expect(image.colorSpace?.model == (rgb ? CGColorSpaceModel.rgb : .monochrome))
            let rowBytes = expectedWidth * (rgb ? 4 : 1)
            let decodedLayout: CGImageAlphaInfo = rgb ? .premultipliedLast : .none
            var samples = [UInt8](repeating: 0, count: rowBytes * target)
            try samples.withUnsafeMutableBytes { buffer in
                let context = try #require(CGContext(data: buffer.baseAddress, width: expectedWidth, height: target,
                    bitsPerComponent: 8, bytesPerRow: rowBytes, space: space, bitmapInfo: decodedLayout.rawValue))
                context.draw(image, in: CGRect(x: 0, y: 0, width: expectedWidth, height: target))
            }
            return samples
        }
        let actual = try pixels(output)
        let control = try pixels(reference)
        if content == .colorPatch {
            let center = (target / 2 * expectedWidth + expectedWidth / 2) * 4
            #expect(actual[center] > 200 && actual[center + 1] < 50 && actual[center + 2] < 50)
        }
        let differences = zip(actual, control).map { abs(Int($0) - Int($1)) }
        #expect(differences.reduce(0, +) < actual.count)
        #expect(differences.allSatisfy { $0 < 24 }) // A missing stroke can hide in the page average.
    }

    @Test("一个窗口取消不影响另一窗口处理")
    func independentRuns() async throws {
        let root = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = try await EngineDescriptor.probe().get()
        let a = root.appendingPathComponent("A")
        let b = root.appendingPathComponent("B")
        for folder in [a, b] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for name in ["one.webp", "two.webp"] { try writeSpread(folder.appendingPathComponent(name)) }
        }

        let (finished, completion) = AsyncStream<Int>.makeStream()
        let firstState = ProcessingStateManager(), secondState = ProcessingStateManager()
        let first = ImageProcessor(stateManager: firstState, logger: ProcessingLogger(),
            detector: { .success(engine) }, notify: { _, _ in Issue.record("Cancelled run completed") })
        let second = ImageProcessor(stateManager: secondState, logger: ProcessingLogger(),
            detector: { .success(engine) }, notify: { summary, _ in completion.yield(summary.success) })
        first.checkEngine()
        second.checkEngine()
        await first.waitForDetection()
        await second.waitForDetection()

        let output = root.appendingPathComponent("output")
        first.processImages(inputDir: a, outputDir: output, parameters: workerParameters)
        second.processImages(inputDir: b, outputDir: output, parameters: workerParameters)
        await first.cancelAndWait()
        var iterator = finished.makeAsyncIterator()
        #expect(await iterator.next() == 2)
        #expect(!first.hasActiveWork && !firstState.isProcessing)
        #expect(secondState.successCount == 2 && secondState.failedCount == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: output.appendingPathComponent("B").path).count == 4)
    }

    @Test("检测后组件丢失，中断本轮并允许恢复后重试")
    func unavailableAtLaunch() async throws {
        let root = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = try await EngineDescriptor.probe().get()
        let app = root.appendingPathComponent("Moved.app")
        let helper = app.appendingPathComponent("Contents/MacOS/Me2ComicWorker")
        try FileManager.default.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: engine.executable, to: helper)
        let bundle = try #require(Bundle(url: app))
        let state = ProcessingStateManager()
        let processor = ImageProcessor(stateManager: state, logger: ProcessingLogger(), detector: {
            await EngineDescriptor.probe(in: bundle)
        }, notify: { _, _ in Issue.record("Failed startup reported completion") })
        processor.checkEngine()
        await processor.waitForDetection()
        try #require(processor.engineStatus.engine?.executable.path == helper.path)
        try FileManager.default.removeItem(at: helper)
        try writeSpread(root.appendingPathComponent("p.webp"))
        processor.processImages(inputDir: root, outputDir: root.appendingPathComponent("out"), parameters: workerParameters)
        while processor.hasActiveWork { try await Task.sleep(for: .milliseconds(10)) }
        if case .failed(.workerUnavailable) = processor.engineStatus {} else { Issue.record("Engine failure hidden") }
        #expect(!state.isProcessing && state.currentProcessedImages == 0)

        processor.checkEngine()
        await processor.waitForDetection()
        #expect(processor.engineStatus.engine == nil)
        try FileManager.default.copyItem(at: engine.executable, to: helper)
        processor.checkEngine()
        await processor.waitForDetection()
        #expect(processor.engineStatus.engine?.executable.path == helper.path)
    }
}

@Suite("Worker 启动握手", .serialized, .timeLimit(.minutes(1)))
struct WorkerHandshakeTests {
    private func fixture(in root: URL, script: String) throws -> URL {
        let executable = root.appendingPathComponent("fixture")
        try ("#!/bin/sh\n" + script).write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        return executable
    }

    @Test("握手成功后不限制单图处理用时")
    func slowImage() async throws {
        let root = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: root) }
        let plan = ImagePlan.make(input: root.appendingPathComponent("book.png"), dimensions: (2, 3),
                                  directory: root, duplicate: false, parameters: workerParameters)
        let script = try fixture(in: root, script: """
        sleep 0.05
        echo '{"version":"delayed"}'
        read -r job
        sleep 0.8
        echo '{"id":"\(plan.job.id.uuidString)"}'
        """)
        let (connection, info) = try await WorkerConnection.start(at: script, handshakeTimeout: .milliseconds(500))
        #expect(info.version == "delayed")
        let response = try await connection.process(plan.job)
        #expect(response.id == plan.job.id && response.failure == nil)
        #expect(await connection.finish().status == 0)
    }

    @Test("无握手时回收进程，忽略 TERM 时仍可退出并重试", arguments: [false, true])
    func timeoutAndRetry(ignoreTermination: Bool) async throws {
        let root = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: root) }
        let real = try await EngineDescriptor.probe().get()
        let script = try fixture(in: root, script: """
        if [ -e "$0.pid" ]; then exec "\(real.executable.path)"; fi
        \(ignoreTermination ? "trap '' TERM" : ":")
        echo $$ > "$0.pid"
        exec /bin/sleep 30
        """)
        do {
            let (connection, _) = try await WorkerConnection.start(at: script, handshakeTimeout: .milliseconds(500))
            _ = await connection.finish()
            Issue.record("Unresponsive worker was accepted")
        } catch {
            #expect(error.localizedDescription.hasPrefix(String(localized: "WorkerHandshakeTimeout")))
            if ignoreTermination { #expect(error.localizedDescription.contains("Me2ComicWorker (9)")) }
        }
        let raw = try String(contentsOf: script.appendingPathExtension("pid"), encoding: .utf8)
        let pid = try #require(Int32(raw.trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(kill(pid, 0) == -1 && errno == ESRCH)
        let (connection, info) = try await WorkerConnection.start(at: script)
        #expect(info.version == real.version)
        #expect(await connection.finish().status == 0)
    }

    @Test("等待握手时用户取消优先于超时")
    func cancellation() async throws {
        let root = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: root) }
        let script = try fixture(in: root, script: "echo $$ > \"$0.pid\"\nexec /bin/sleep 30\n")
        let marker = script.appendingPathExtension("pid")
        let task = Task { try await WorkerConnection.start(at: script) }
        var pid: Int32?
        let deadline = ContinuousClock.now + .seconds(3)
        while pid == nil, ContinuousClock.now < deadline {
            if let line = try? String(contentsOf: marker, encoding: .utf8) {
                pid = Int32(line.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            await Task.yield()
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        let workerPID = try #require(pid)
        #expect(kill(workerPID, 0) == -1 && errno == ESRCH)
    }
}
