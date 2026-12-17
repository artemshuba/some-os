import NetworkLink
import someOS

/// Test-only link consumer. The host observes each acknowledgement independently over Ethernet.
public enum NetworkProbe: DomainProgram {
    public static let name: StaticString = "network probe"

    public static func run(_ grant: borrowing ProbeGrant) async {
        do throws(ChannelError) {
            let ready = try await grant.reports.receive()
            guard ready.maximumBytes == 1514, ready.accepted else { return }
            let address = ready.address
            let input = try await grant.input.receive()

            if !grant.exchange {
                // In the stop round the closed channel ends this wait. In the fault round
                // keep a copy across reset and cause a transmit while RX remains posted.
                let first = try await input.receive()
                guard ProbePacket.matches(first, sequence: 301, address: address) else { return }
                try await grant.retained.send(first)
                _ = try await send(301, from: address, grant)
                return
            }

            let initial = try await send(0, from: address, grant)
            guard initial.transmitted == 1, initial.received == 0 else { return }
            try await grant.result.send(initial)
            let last = try await exchange(on: grant, input: input, address: address)
            try await grant.result.send(last)
            let recovered = try await overload(on: grant, input: input, address: address)
            _ = consume input
            try await grant.result.send(recovered)
            guard try await grant.resume.receive() else { return }
            let final = try await send(260, from: address, grant)
            try await grant.result.send(final)
        } catch {
            return
        }
    }

    private static func exchange(
        on grant: borrowing ProbeGrant, input: borrowing Receiver<LinkFrame>, address: UInt64
    ) async throws(ChannelError) -> LinkReport {
        var last: LinkReport?
        var retained: LinkFrame?

        for sequence in 1...256 {
            let frame = try await input.receive()
            guard ProbePacket.matches(frame, sequence: sequence, address: address) else { throw .closed }
            if sequence == 1 { retained = consume frame }
            let reply = try await send(sequence, from: address, grant)
            last = reply
            // The peer can see this TX and send its next request before the actor reports completion.
            guard reply.accepted, reply.transmitted == sequence + 1, reply.dropped == 0,
                (sequence...min(sequence + 1, 256)).contains(reply.received)
            else { throw .closed }
        }

        guard let last, let first = retained.take(), ProbePacket.matches(first, sequence: 1, address: address) else {
            throw .closed
        }

        return last
    }

    private static func overload(
        on grant: borrowing ProbeGrant, input: borrowing Receiver<LinkFrame>, address: UInt64
    ) async throws(ChannelError) -> LinkReport {
        // Wait until all eight extra packets were handled. Four fill the delivery quota.
        guard try await grant.resume.receive() else { throw .closed }
        let busy = try await send(257, from: address, grant)
        guard busy.received == 264, busy.dropped == 4 else { throw .closed }

        for _ in 0..<4 {
            _ = try await input.receive()
        }

        _ = try await send(258, from: address, grant)
        let check = try await input.receive()
        guard ProbePacket.matches(check, sequence: 259, address: address) else { throw .closed }
        return try await send(259, from: address, grant)
    }

    private static func send(_ sequence: Int, from address: UInt64, _ grant: borrowing ProbeGrant)
        async throws(ChannelError) -> LinkReport
    {
        guard var page = try? grant.allowance.take(pages: 1) else { throw .closed }
        page.withMutableBytes { ProbePacket.write(&$0, sequence: sequence, address: address) }
        try await grant.output.send(Pair(FrameRange(length: ProbePacket.length(sequence)), page))
        return try await grant.reports.receive()
    }
}
