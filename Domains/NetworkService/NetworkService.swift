import IPv4
import NetworkLink
import someOS

/// One task owns the interface. A clock sample wakes it even on an idle link.
public enum NetworkService: DomainProgram {
    /// The domain name recorded on termination.
    public static let name: StaticString = "IPv4"

    /// Bound a wake to one full receive queue even under sustained input.
    private static let batchSize = 4

    /// Runs until the link or clock closes, or the publisher moves time backwards.
    public static func run(_ grant: borrowing ServiceGrant) async {
        do throws(ChannelError) {
            let ready = try await grant.reports.receive()
            guard var stack = NetworkStack(link: ready, grant: grant) else { return }
            var now = MonotonicInstant(nanoseconds: 0)

            while true {
                let sample = try await grant.clock.receive()
                guard sample >= now.nanoseconds, !grant.input.isAbandoned else { return }
                now = MonotonicInstant(nanoseconds: sample)

                if stack.isDue(now) {
                    try await drain(nil, stack: &stack, grant: grant, now: now)
                }

                for _ in 0..<batchSize {
                    guard let frame = grant.input.receiveWithoutWaiting() else { break }
                    let reply = stack.receive(frame, now: now)
                    try await drain(reply, stack: &stack, grant: grant, now: now)
                }

                try await grant.progress.send(stack.progress)
            }
        } catch {
            return
        }
    }

    private static func drain(
        _ reply: Transmission?, stack: inout NetworkStack, grant: borrowing ServiceGrant, now: MonotonicInstant
    ) async throws(ChannelError) {
        var pending = reply

        while let transmission = pending ?? stack.next(now) {
            pending = nil
            guard let frame = stack.frame(for: transmission, using: grant.allowance) else { throw .closed }
            try await grant.output.send(frame)
            let report = try await grant.reports.receive()
            guard report.accepted else { throw .closed }
            stack.progress.transmitted &+= 1
        }
    }
}
