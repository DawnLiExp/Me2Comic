import Foundation

/// All reservations belong to one run and finish before worker tasks are created.
enum PathCollisionManager {
    typealias Entry = (input: URL, plan: ImagePlan)

    static func resolve(_ entries: inout [Entry]) throws {
        var owners: [String: Int] = [:]
        var displaced = Set<Int>()

        // Reserve every natural name first. A spread takes precedence over a single
        // page; use the source path to break ties independently of enumeration order.
        for index in entries.indices {
            try Task.checkCancellation()
            let entry = entries[index]
            for url in entry.plan.destinations {
                let key = url.path.lowercased()
                if let other = owners[key] {
                    let pages = entry.plan.destinations.count
                    let previous = entries[other]
                    let wins = pages == previous.plan.destinations.count
                        ? entry.input.path < previous.input.path
                        : pages > previous.plan.destinations.count
                    displaced.insert(wins ? other : index)
                    if !wins { continue }
                }
                owners[key] = index
            }
        }

        // Only collisions need sorting. For a single that lost to a spread, use
        // "001-3.jpg" or later: "001-2-1.jpg" would sort between the two pages.
        for index in displaced.sorted(by: { entries[$0].input.path < entries[$1].input.path }) {
            let pages = entries[index].plan.destinations
            let first = pages[0]
            let folder = first.deletingLastPathComponent()
            let stem = first.deletingPathExtension().lastPathComponent
            let owner = owners[first.path.lowercased()]!
            let spread = entries[owner].plan.destinations.count == 2
            let base = spread ? String(stem.dropLast(2)) : stem
            let suffixes = pages.count == 2 ? ["-1.jpg", "-2.jpg"] : [".jpg"]
            var number = spread ? 3 : 1
            while true {
                try Task.checkCancellation()
                let candidates = suffixes.map { folder.appendingPathComponent("\(base)-\(number)" + $0, isDirectory: false) }
                if candidates.allSatisfy({ owners[$0.path.lowercased()] == nil }) {
                    for url in candidates { owners[url.path.lowercased()] = index }
                    entries[index].plan.destinations = candidates
                    break
                }
                number += 1
            }
        }
    }
}
