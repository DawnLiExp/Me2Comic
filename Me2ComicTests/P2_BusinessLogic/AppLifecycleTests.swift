import AppKit
import Testing
@testable import Me2Comic

@MainActor
private final class LifecycleProcessor: ImageProcessor {
    var working = true
    var cleanupCount = 0
    override var hasActiveWork: Bool { working }
    override func cancelAndWait() async { cleanupCount += 1; working = false }
}

@Suite("窗口与应用退出协调", .serialized)
@MainActor
struct AppLifecycleTests {
    private func window() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 700), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }
    private func processor() -> LifecycleProcessor {
        LifecycleProcessor(stateManager: ProcessingStateManager(), logger: ProcessingLogger(), detector: {
            .success(EngineDescriptor(executable: URL(fileURLWithPath: "/fixture/worker"), version: "fixture"))
        })
    }
    private func defaults() -> UserDefaults {
        UserDefaults(suiteName: "Me2Comic.lifecycle.tests.\(UUID())")!
    }

    @Test("拒绝退出保留运行任务，重复退出不重复确认")
    func rejectQuit() async {
        var confirmations = 0
        var replies: [Bool] = []
        let lifecycle = AppLifecycle(confirmStop: { _ in confirmations += 1; return false }, replyTermination: { replies.append($0) })
        let window = window(), processor = processor()
        lifecycle.register(window: window, processor: processor, settings: AppSettingsStore(defaults: defaults()))
        #expect(lifecycle.requestTermination() == .terminateLater)
        #expect(lifecycle.requestTermination() == .terminateCancel)
        await lifecycle.waitForTransition()
        #expect(confirmations == 1)
        #expect(replies == [false])
        #expect(processor.cleanupCount == 0)
        #expect(!processor.isClosing)
    }

    @Test("确认退出会清理全部窗口并保存最新输入")
    func approveQuit() async {
        var replies: [Bool] = []
        let lifecycle = AppLifecycle(confirmStop: { _ in true }, replyTermination: { replies.append($0) })
        let first = window(), second = window()
        let p1 = processor(), p2 = processor()
        let store = defaults()
        let settings = AppSettingsStore(defaults: store)
        let firstSettings = AppSettingsStore(defaults: store)
        lifecycle.register(window: first, processor: p1, settings: firstSettings)
        lifecycle.register(window: second, processor: p2, settings: settings)
        settings.resizeHeight = "1200"
        lifecycle.parametersChanged(in: settings)
        firstSettings.quality = "91"
        lifecycle.parametersChanged(in: firstSettings)
        #expect(lifecycle.requestTermination() == .terminateLater)
        await lifecycle.waitForTransition()
        #expect(replies == [true])
        #expect(p1.cleanupCount == 1 && p2.cleanupCount == 1)
        #expect(store.string(forKey: AppSettingsStore.Keys.quality) == "91")
        #expect(store.string(forKey: AppSettingsStore.Keys.resizeHeight) == firstSettings.resizeHeight)
        #expect(lifecycle.requestTermination() == .terminateNow)
    }

    @Test("未修改的窗口关闭时不会覆盖另一窗口已保存的整套参数")
    func closeUneditedWindow() async throws {
        let store = defaults()
        let editor = AppSettingsStore(defaults: store)
        let other = AppSettingsStore(defaults: store)
        let first = window(), second = window()
        let lifecycle = AppLifecycle(confirmStop: { _ in true })
        lifecycle.register(window: first, processor: processor(), settings: editor)
        lifecycle.register(window: second, processor: processor(), settings: other)
        editor.quality = "92"
        editor.useGrayColorspace = false
        lifecycle.parametersChanged(in: editor)
        let deadline = ContinuousClock.now + .seconds(3)
        while store.string(forKey: AppSettingsStore.Keys.quality) != "92", ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.string(forKey: AppSettingsStore.Keys.quality) == "92")
        #expect(!lifecycle.windowShouldClose(second))
        await lifecycle.waitForTransition()
        let reopened = AppSettingsStore(defaults: store, loadSavedDirectories: false)
        #expect(reopened.quality == "92" && !reopened.useGrayColorspace)
    }

    @Test("交替编辑后立即关闭或重启，只补存最后编辑的窗口", arguments: [true, false])
    func flushLatestEditor(restart: Bool) async {
        let store = defaults()
        let a = AppSettingsStore(defaults: store), b = AppSettingsStore(defaults: store)
        let first = window(), second = window()
        let lifecycle = AppLifecycle(confirmStop: { _ in true }, launchReplacement: {}, requestExit: {})
        lifecycle.register(window: first, processor: processor(), settings: a)
        lifecycle.register(window: second, processor: processor(), settings: b)
        a.quality = "62"
        lifecycle.parametersChanged(in: a)
        b.resizeHeight = "1880"
        lifecycle.parametersChanged(in: b)
        a.quality = "90"
        a.threadCount = 1
        a.batchSize = "12"
        lifecycle.parametersChanged(in: a)
        if restart {
            await lifecycle.restart()
        } else {
            #expect(!lifecycle.windowShouldClose(first))
            await lifecycle.waitForTransition()
        }
        let latest = AppSettingsStore(defaults: store, loadSavedDirectories: false)
        #expect(latest.quality == "90" && latest.resizeHeight == a.resizeHeight)
        #expect(latest.threadCount == 1 && latest.batchSize == "12")
    }

    @Test("关闭最后主窗口请求退出，设置窗口不被登记")
    func lastWindow() {
        var exits = 0
        let lifecycle = AppLifecycle(requestExit: { exits += 1 })
        let main = window(), settingsWindow = window()
        let p = processor()
        lifecycle.register(window: main, processor: p, settings: AppSettingsStore(defaults: defaults()))
        #expect(!lifecycle.windowShouldClose(main))
        #expect(exits == 1)
        #expect(settingsWindow.delegate == nil)
    }

    @Test("关闭非最后窗口只取消该窗口任务")
    func individualWindow() async {
        var exits = 0
        let lifecycle = AppLifecycle(confirmStop: { _ in true }, requestExit: { exits += 1 })
        let first = window(), second = window()
        let p1 = processor(), p2 = processor()
        lifecycle.register(window: first, processor: p1, settings: AppSettingsStore(defaults: defaults()))
        lifecycle.register(window: second, processor: p2, settings: AppSettingsStore(defaults: defaults()))
        #expect(!lifecycle.windowShouldClose(first))
        await lifecycle.waitForTransition()
        #expect(exits == 0)
        #expect(p1.cleanupCount == 1 && p2.cleanupCount == 0)
    }

    @Test("重启失败保留应用并解除操作锁")
    func restartFailure() async {
        var exits = 0, errors = 0
        let lifecycle = AppLifecycle(confirmStop: { _ in true }, launchReplacement: { throw CocoaError(.fileNoSuchFile) }, requestExit: { exits += 1 }, reportRestartError: { _ in errors += 1 })
        let window = window(), p = processor()
        lifecycle.register(window: window, processor: p, settings: AppSettingsStore(defaults: defaults()))
        await lifecycle.restart()
        #expect(p.cleanupCount == 1)
        #expect(exits == 0 && errors == 1)
        #expect(!p.isClosing && !lifecycle.isBusy)
    }
}

@Suite("日志生命周期")
@MainActor
struct ProcessingLoggerTests {
    private final class Reference {
        weak var value: ProcessingLogger?
    }

    @Test("临时处理器销毁后，有日志和无日志的对象都能释放")
    func releasesLoggers() async {
        let references = (0..<40).map { index in
            let logger = ProcessingLogger()
            let processor = ImageProcessor(stateManager: ProcessingStateManager(), logger: logger)
            let reference = Reference()
            reference.value = processor.logger
            if index.isMultiple(of: 2) { processor.logger.appendLog("test") }
            return reference
        }
        let deadline = ContinuousClock.now + .seconds(2)
        while references.contains(where: { $0.value != nil }), ContinuousClock.now < deadline {
            await Task.yield()
        }
        #expect(references.compactMap(\.value).isEmpty)
    }

    @Test("日志仍保留最近 100 条，按写入顺序显示")
    func visibleMessages() async {
        weak var released: ProcessingLogger?
        do {
            let logger = ProcessingLogger()
            released = logger
            for index in 0..<105 { logger.appendLog(String(index)) }
            let deadline = ContinuousClock.now + .seconds(2)
            while logger.logMessages.last?.message != "104", ContinuousClock.now < deadline {
                await Task.yield()
            }
            #expect(logger.logMessages.map(\.message) == (5..<105).map(String.init))
        }
        #expect(released == nil)
    }
}
