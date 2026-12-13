import SwiftOS

/// What a typed domain may write: the domain rules must accept all of it.
///
/// Literal constants, global and static; actors, task groups and child tasks; value types and
/// classes of its own; the attributes that grant nothing.
let greeting = "hello"
let attempts = -3

enum Limits {
    static let rounds = 4
    static let ratio = 0.5
    static let enabled = true
    static let name: StaticString = "allowed"
}

/// A counter no other domain can reach.
actor Counter {
    private var count = 0

    @discardableResult
    func add(_ amount: Int) -> Int {
        count += amount
        return count
    }
}

/// Counts in child tasks and writes the total.
public enum Allowed: DomainProgram {
    public static let name: StaticString = "allowed"

    public static func run(_ console: borrowing Console) async {
        let counter = Counter()

        await withDiscardingTaskGroup { group in
            for round in 0..<Limits.rounds {
                group.addTask { await counter.add(round) }
            }
        }

        let total = await counter.add(0)
        await console.write("\(greeting): \(total) after \(Limits.rounds) rounds, \(attempts) attempts")
        apply { await counter.add(1) }
    }

    /// Takes a closure it keeps, so `@escaping` and `@Sendable` are allowed.
    @inline(never)
    static func apply(_ body: @escaping @Sendable () async -> Void) {
        _ = body
    }
}
