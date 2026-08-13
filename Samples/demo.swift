import Foundation

/// A tiny scheduler. // תור משימות פשוט
@MainActor
final class Scheduler<Item: Sendable> {
    private var queue: [Item] = []
    private let limit: Int

    init(limit: Int = 16) {
        self.limit = limit
    }

    // مُجَدْوِل المهام — Arabic comment inside LTR code
    func enqueue(_ item: Item) throws {
        guard queue.count < limit else {
            throw SchedulerError.full(capacity: limit)
        }
        queue.append(item)
    }

    var summary: String {
        "\(queue.count)/\(limit) items · \(Double(queue.count) / Double(limit) * 100.0)%"
    }
}

enum SchedulerError: Error {
    case full(capacity: Int)
}

let numbers = [0x1F, 0b1010, 1_000_000, 3.14159e-2]
let greeting = """
Multi-line string with \(numbers.count) values
שלום עולם — Hebrew inside a Swift string literal
"""
