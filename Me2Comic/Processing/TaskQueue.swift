//
//  TaskQueue.swift
//  Me2Comic
//
//  Created by Me2 on 2025/9/7.
//

import Foundation

/// Priority levels for batch processing tasks
enum TaskPriority: Int, Comparable, Sendable {
    case high = 0 // Isolated directories (double-page, requires splitting)
    case medium = 1 // High-resolution global batch
    case normal = 2 // Normal-resolution global batch
    
    static func < (lhs: TaskPriority, rhs: TaskPriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Workers take whole batches from a shared queue. Swift's stable sort keeps
/// the original order for batches of equal priority and size.
actor TaskQueue {
    private var pending: ArraySlice<BatchTask>

    init(_ batches: [BatchTask]) {
        pending = batches.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
            return lhs.images.count > rhs.images.count
        }[...]
    }

    func next() -> BatchTask? {
        pending.popFirst()
    }
}
