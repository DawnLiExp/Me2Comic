import Foundation
import Testing
@testable import Me2Comic

@Suite("内置 CLI", .timeLimit(.minutes(1)))
struct CLITests {
    private func invoke(_ cli: URL, _ arguments: [String], expecting status: Int32 = 0) throws -> [[String: Any]] {
        let process = Process()
        let output = Pipe()
        process.executableURL = cli
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        #expect(process.terminationReason == .exit)
        #expect(process.terminationStatus == status)
        return try data.split(separator: 0x0A).map { line in
            try #require(JSONSerialization.jsonObject(with: Data(line)) as? [String: Any])
        }
    }

    private func request(in root: URL, books: [String], outputs: [String: String] = [:]) throws -> [String] {
        let parameters = try JSONSerialization.jsonObject(with: JSONEncoder().encode(workerParameters))
        let jobs = books.map { ["id": $0, "input": root.appendingPathComponent($0).path,
                                "output": root.appendingPathComponent(outputs[$0] ?? "out").path] }
        let json = try JSONSerialization.data(withJSONObject: ["settings": ["parameters": parameters], "jobs": jobs])
        let file = root.appendingPathComponent("request.json")
        try json.write(to: file)
        return ["process", "--request", file.path]
    }

    @Test("整批请求写入前检查其他输出组的原图目录")
    func protectLaterInput() throws {
        let root = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: root) }
        let cli = try #require(Bundle.main.url(forAuxiliaryExecutable: "me2comic-cli"))
        for name in ["A", "out/A"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try writeSpread(root.appendingPathComponent("A/page.webp"))
        let source = root.appendingPathComponent("out/A/page-1.jpg")
        let original = Data("original".utf8)
        try original.write(to: source)
        let arguments = try request(in: root, books: ["A", "out/A"], outputs: ["out/A": "elsewhere"])
        let events = try invoke(cli, arguments, expecting: 2)
        #expect(events.first?["event"] as? String == "error")
        #expect(try Data(contentsOf: source) == original)
    }

    @Test("成品目录的符号链接指向原图，或不同卷共用同一成品目录，均拒绝写入")
    func overlappingDestinations() throws {
        let files = FileManager.default
        let root = try temporaryBook()
        defer { try? files.removeItem(at: root) }
        let cli = try #require(Bundle.main.url(forAuxiliaryExecutable: "me2comic-cli"))
        for name in ["A", "elsewhere/A", "out"] {
            try files.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try writeSpread(root.appendingPathComponent("A/01.webp"))
        let duplicate = try request(in: root, books: ["A", "elsewhere/A"])
        #expect(try invoke(cli, duplicate, expecting: 2).first?["event"] as? String == "error")
        try files.createSymbolicLink(at: root.appendingPathComponent("out/A"),
                                     withDestinationURL: root.appendingPathComponent("A"))
        let linked = try request(in: root, books: ["A"])
        let error = try #require(try invoke(cli, linked, expecting: 2).first?["error"] as? String)
        #expect(error.contains("out/A"))
        #expect(try files.contentsOfDirectory(atPath: root.appendingPathComponent("A").path) == ["01.webp"])
    }

    @Test("读取目录失败与空卷分别说明，正常卷继续")
    func missingAndEmptyBooks() throws {
        let root = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: root) }
        let cli = try #require(Bundle.main.url(forAuxiliaryExecutable: "me2comic-cli"))
        for name in ["empty", "valid"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try writeSpread(root.appendingPathComponent("valid/ok.webp"))
        let args = try request(in: root, books: ["missing", "empty", "valid"])
        let events = try invoke(cli, args, expecting: 1)
        let results = try #require(events.last?["results"] as? [[String: Any]])
        #expect(results.compactMap { $0["status"] as? String } == ["failed", "failed", "succeeded"])
        let missing = try #require(results[0]["error"] as? String)
        #expect(missing.contains("missing"))
        #expect(!missing.contains(String(format: String(localized: "NoImagesInDir"), root.appendingPathComponent("missing").path)))
        #expect((results[1]["error"] as? String)?.contains("empty") == true)
    }

    @Test("跨批次同名时双页连续，单页避开已占用的第三个编号")
    func orderedSpread() throws {
        let root = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: root) }
        let cli = try #require(Bundle.main.url(forAuxiliaryExecutable: "me2comic-cli"))
        let book = root.appendingPathComponent("A")
        try FileManager.default.createDirectory(at: book, withIntermediateDirectories: true)
        let single = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAE0lEQVR4nGNk+M/AwMDABCIYGAAMHgEDrNiLpwAAAABJRU5ErkJggg=="))
        for stem in ["001-2", "001-3", "001-2-1"] {
            try single.write(to: book.appendingPathComponent(stem + ".png"))
        }
        try writeSpread(book.appendingPathComponent("001.webp"))
        let events = try invoke(cli, request(in: root, books: ["A"]))
        let results = try #require(events.last?["results"] as? [[String: Any]])
        let paths = try #require(results.first?["outputs"] as? [String])
        #expect(paths.map { URL(fileURLWithPath: $0).lastPathComponent } ==
                ["001-1.jpg", "001-2.jpg", "001-2-1.jpg", "001-3.jpg", "001-4.jpg"])
    }

    @Test("随 App 安装，按卷返回本次提交的文件和失败结果")
    func embeddedCLI() throws {
        let cli = try #require(Bundle.main.url(forAuxiliaryExecutable: "me2comic-cli"))
        let version = try #require(invoke(cli, ["--version"]).first)
        #expect(version["protocolVersion"] as? String == "1")
        #expect(version["version"] as? String == Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)

        let root = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["A", "B", "out/A"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try writeSpread(root.appendingPathComponent("A/01.webp"))
        try Data("bad".utf8).write(to: root.appendingPathComponent("B/02.jpg"))
        try Data("previous".utf8).write(to: root.appendingPathComponent("out/A/01-1.jpg"))
        try Data("unrelated".utf8).write(to: root.appendingPathComponent("out/A/other.jpg"))
        let events = try invoke(cli, request(in: root, books: ["B", "A"]), expecting: 1)
        #expect(events.compactMap { $0["event"] as? String } == ["job_started", "job_started", "job_result", "job_result", "summary"])
        let results = try #require(events.last?["results"] as? [[String: Any]])
        #expect(results.compactMap { $0["id"] as? String } == ["B", "A"])
        #expect(results.compactMap { $0["status"] as? String } == ["failed", "succeeded"])
        let outputs = try #require(results.last?["outputs"] as? [String])
        #expect(outputs.map { URL(fileURLWithPath: $0).lastPathComponent } == ["01-1.jpg", "01-2.jpg"])

        let invalid = try invoke(cli, request(in: root, books: ["A", "A"]), expecting: 2)
        #expect(invalid.first?["event"] as? String == "error")
    }

    @Test("查询不启动 Worker，取消保留状态且无底层异常文字", arguments: ["TERM", "INT"])
    func lazyStartAndCancel(signal: String) throws {
        let root = try temporaryBook()
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appendingPathComponent("Fixture.app/Contents/MacOS")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let cli = bin.appendingPathComponent("me2comic-cli")
        let original = try #require(Bundle.main.url(forAuxiliaryExecutable: "me2comic-cli"))
        try FileManager.default.copyItem(at: original, to: cli)
        let worker = bin.appendingPathComponent("Me2ComicWorker")
        let marker = worker.appendingPathExtension("pids")
        // Signal the CLI only after receiving a real job. A separate probe exits on EOF.
        let script = """
        #!/bin/sh
        echo $$ >> "$0.pids"
        echo '{"version":"fixture"}'
        read -r job || exit 0
        kill -\(signal) "$PPID"
        exec /bin/sleep 10
        """
        try script.write(to: worker, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: worker.path)
        _ = try invoke(cli, ["--version"])
        let settings = try #require(invoke(cli, ["settings"]).first)
        #expect(settings["parameters"] != nil)
        #expect(!FileManager.default.fileExists(atPath: marker.path))

        try writeSpread(bin.appendingPathComponent("p.webp"))
        let events = try invoke(cli, request(in: root, books: ["Fixture.app/Contents/MacOS"]), expecting: 130)
        let results = try #require(events.last?["results"] as? [[String: Any]])
        #expect(results.first?["status"] as? String == "cancelled")
        #expect(results.first?["error"] == nil)
        let pids = try String(contentsOf: marker, encoding: .utf8).split(separator: "\n")
        #expect(pids.count == 1)
        let pid = try #require(pids.last.flatMap { Int32($0) })
        #expect(kill(pid, 0) == -1)
    }
}
