import SwiftOS

/// A typed domain that fails at once, in the way its grant names: the kernel must end it alone and
/// go on.
///
/// Before it fails it leaves a task waiting to send on a full channel of its own, so that its end
/// finds a send in the middle of its wait: the kernel must give back everything that send involved.
public enum Faulter: DomainProgram {
    public static let name: StaticString = "faulter"

    /// How many elements the recursion keeps in each frame, so that it reaches its stack's end soon.
    private static let frameElementCount = 32

    public static func run(_ grant: borrowing FaulterGrant) async {
        await leaveASendWaiting()

        switch grant.fault {
        case .overflow:
            _ = sum(grant.number, grant.number)

        case .indexOutOfRange:
            let values = [1, 2, 3]
            _ = values[grant.number]

        case .recursion:
            _ = descend(from: grant.number)

        case .hoarding:
            _ = hoard(arraysOf: grant.number)

        case .diving:
            _ = dive(from: grant.number)
        }
    }

    /// Starts a task that fills a channel of one and then waits to send a second message, and lets it
    /// begin waiting.
    private static func leaveASendWaiting() async {
        Task {
            do throws(ChannelError) {
                let channel = try makeChannel(of: Int.self, capacity: 1)
                let sender = channel.first
                let receiver = channel.second
                try await sender.send(1)
                try await sender.send(2)
                _ = consume receiver
            } catch {
                return
            }
        }

        await Task.yield()
    }

    /// `first` plus `second`, checked.
    @inline(never)
    private static func sum(_ first: Int, _ second: Int) -> Int {
        first + second
    }

    /// Calls itself with one less, keeping a frame of elements live across the call, until `depth`
    /// reaches zero, which it never does from a large number before the stack runs out.
    @inline(never)
    private static func descend(from depth: Int) -> Int {
        guard depth > 0 else {
            return 0
        }

        let frame = [Int](repeating: depth, count: frameElementCount)
        return descend(from: depth - 1) &+ frame[depth % frameElementCount]
    }

    /// Asks the kernel for a channel and calls itself with one less, keeping the channel across the
    /// call, until `depth` reaches zero, which it never does from a large number before the stack
    /// runs out; returns how many channels it got. Once the domain holds as many capabilities as it
    /// may, each request is still a kernel call, which refuses.
    @inline(never)
    private static func dive(from depth: Int) -> Int {
        guard depth > 0 else {
            return 0
        }

        let channel = try? makeChannel(of: Int.self, capacity: 1)
        let below = dive(from: depth - 1)
        return below &+ (channel == nil ? 0 : 1)
    }

    /// Keeps arrays of `count` elements for as long as the heap gives them; returns how many it
    /// kept, which it never does before the heap runs out.
    private static func hoard(arraysOf count: Int) -> Int {
        var kept: [[Int]] = []

        while kept.count < Int.max {
            kept.append([Int](repeating: kept.count, count: count))
        }

        return kept.count
    }
}
