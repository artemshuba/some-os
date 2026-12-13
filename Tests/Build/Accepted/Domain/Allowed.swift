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

/// Plain data a domain sends: it says it is transferable, and the compiler proves it holds no
/// reference.
struct Reading: Transferable, BitwiseCopyable {
    var sensor: Int
    var value: Double
}

/// Channels a domain makes and uses: a request with its answer's sender, split and answered.
enum Exchange {
    /// Sends a reading with a sender to answer on, answers it, and receives the answer.
    static func roundTrip() async throws(ChannelError) -> Int {
        let requests = try makeChannel(of: Pair<Reading, Sender<Int>>.self, capacity: 2)
        let answers = try makeChannel(of: Int.self, capacity: 1)
        let requestSender = requests.first
        let requestReceiver = requests.second
        let answerSender = answers.first
        let answerReceiver = answers.second

        try await requestSender.send(Pair(Reading(sensor: 1, value: 0.5), try answerSender.duplicate()))
        let request = try await requestReceiver.receive()
        let reading = request.first
        let replyTo = request.second
        try await replyTo.send(reading.sensor)
        return try await answerReceiver.receive()
    }
}
