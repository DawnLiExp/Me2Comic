//
//  TaskQueueTests.swift
//  Me2ComicTests
//
//  P1 Actor concurrency tests for TaskQueue
//

import Testing
import Foundation
@testable import Me2Comic

@Suite("任务优先级队列测试")
struct TaskQueueTests {

    // 辅助方法：创建测试用 BatchTask
    private func createTestTask(id: Int, priority: TaskPriority = .normal, imageCount: Int = 10) -> BatchTask {
        BatchTask(
            images: (0..<imageCount).map { URL(fileURLWithPath: "/tmp/img\($0)_task\(id).jpg") },
            outputDir: URL(fileURLWithPath: "/tmp/out"),
            priority: priority,
            duplicateBaseNames: []
        )
    }

    @Test("按优先级和图片数领取，同级同大小保留原序，每批只领取一次")
    func priorityOrder() async {
        let tasks = [
            createTestTask(id: 0, imageCount: 10),
            createTestTask(id: 1, priority: .high, imageCount: 1),
            createTestTask(id: 2, imageCount: 10),
            createTestTask(id: 3, priority: .medium, imageCount: 3),
            createTestTask(id: 4, imageCount: 50)
        ]
        let queue = TaskQueue(tasks)
        for index in [1, 3, 4, 0, 2] {
            let batch = await queue.next()
            #expect(batch?.images == tasks[index].images)
        }
        #expect(await queue.next() == nil)
    }
}
