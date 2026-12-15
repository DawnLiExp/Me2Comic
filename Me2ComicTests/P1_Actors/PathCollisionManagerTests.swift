import Foundation
import Testing
@testable import Me2Comic

@Suite("跨批次文件名预留")
struct PathCollisionManagerTests {
    private func names(_ inputs: [(String, Int)], duplicate: Set<String> = []) throws -> [String: [String]] {
        let directory = URL(fileURLWithPath: "/output/Book", isDirectory: true)
        var entries: [PathCollisionManager.Entry] = inputs.map { name, width in
            let input = URL(fileURLWithPath: "/input/Book/" + name)
            let plan = ImagePlan.make(input: input, dimensions: (width, 8), directory: directory,
                                      duplicate: duplicate.contains(name), parameters: workerParameters)
            return (input, plan)
        }
        try PathCollisionManager.resolve(&entries)
        return Dictionary(uniqueKeysWithValues: entries.map {
            ($0.input.lastPathComponent, $0.plan.destinations.map(\.lastPathComponent))
        })
    }

    @Test("双页先占用原名，碰撞单页避开已有编号，枚举顺序不影响结果")
    func spreadWins() throws {
        let inputs = [("001-2.png", 2), ("001-3.jpg", 2), ("001.jpg", 5), ("001-1.bmp", 3)]
        let expected = ["001.jpg": ["001-1.jpg", "001-2.jpg"], "001-3.jpg": ["001-3.jpg"],
                        "001-1.bmp": ["001-4.jpg"], "001-2.png": ["001-5.jpg"]]
        #expect(try names(inputs) == expected)
        #expect(try names(inputs.reversed()) == expected)
    }

    @Test("单页撞到左页时也应排在左右页之后")
    func singleAfterSpread() throws {
        let result = try names([("Cover-2.BMP", 3), ("cover.PNG", 4)])
        #expect(result["cover.PNG"] == ["cover-1.jpg", "cover-2.jpg"])
        #expect(result["Cover-2.BMP"] == ["Cover-3.jpg"])
    }

    @Test("同名不同扩展的单页保留扩展标识，衍生重名也不会覆盖")
    func duplicateBases() throws {
        let inputs = [("one.png", 3), ("one.jpg", 3), ("one_png.bmp", 3)]
        let result = try names(inputs, duplicate: ["one.png", "one.jpg"])
        #expect(result["one.png"] == ["one_png.jpg"])
        #expect(result["one.jpg"] == ["one_jpg.jpg"])
        #expect(result["one_png.bmp"] == ["one_png-1.jpg"])
    }

    @Test("两组双页发生重名时保留配对，并跳过已占用的候选")
    func twoSpreads() throws {
        let inputs = [("one.png", 6), ("one.jpg", 4), ("one_png.bmp", 5), ("one_png-3-2.png", 2)]
        let duplicate: Set<String> = ["one.png", "one.jpg"]
        let result = try names(inputs, duplicate: duplicate)
        let reversed = try names(inputs.reversed(), duplicate: duplicate)
        #expect(result == reversed)
        #expect(result["one.png"] == ["one_png-1.jpg", "one_png-2.jpg"])
        #expect(result["one_png.bmp"] == ["one_png-4-1.jpg", "one_png-4-2.jpg"])
        #expect(result["one_png-3-2.png"] == ["one_png-3-2.jpg"])
    }
}
