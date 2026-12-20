import IPv4
import NetworkLink
import someOS

/// The host's end of the network: ARP, ICMP Echo, and the echo services of UDP and TCP on one link.
///
/// One task owns the interface and the connections. It waits on one channel for frames, receipts and
/// questions, until the nearest deadline of a request or a connection, and waits for nothing else: what
/// it sends always has room.
public enum NetworkService: DomainProgram {
    /// The domain name recorded on termination.
    public static let name: StaticString = "IPv4"

    /// How many received frames may wait for the service, each in a page of the driver's allowance. The
    /// driver drops what comes beyond that. A full window of one connection is four frames, and the
    /// acknowledgments of the other direction come with it.
    public static let receiveCount = 8

    /// How many frames may be with the driver at once, each in a page of its own.
    public static let transmitCount = 4

    /// How many of those may be TCP segments, one fewer than ``transmitCount``. The last place is for
    /// answers, which nothing repeats here: without it a busy stream would keep the host from answering ARP.
    private static let segmentTransmitCount = 3

    /// How many events are seen before anything is sent. All segments of a batch are received first, so
    /// that one acknowledgment answers them (RFC 9293, MUST-58).
    private static let batchSize = 8

    /// Room for every frame and receipt there can be, with a question and the two ends of the link: no
    /// relay waits for the main task.
    private static let eventCapacity = 16

    /// Runs until the link closes.
    public static func run(_ grant: borrowing ServiceGrant) async {
        guard let ports = try? await grant.ports.receive() else {
            return
        }

        let receipts = ports.first.second

        guard let ready = try? await receipts.receive(),
            let events = try? makeChannel(of: NetworkEvent.self, capacity: eventCapacity),
            let frameRelay = try? FrameRelay(ports.first.first, events.first),
            let receiptRelay = try? ReceiptRelay(receipts, events.first),
            let questionRelay = try? QuestionRelay(ports.second, events.first)
        else {
            return
        }

        let incoming = events.second

        await withDiscardingTaskGroup { group in
            group.addTask { await frameRelay.listen() }
            group.addTask { await receiptRelay.listen() }
            group.addTask { await questionRelay.listen() }
            try? await serve(grant, over: ready, incoming)
            group.cancelAll()
        }
    }

    /// Sends what there is to send, waits, takes a batch of events, and starts over.
    private static func serve(
        _ grant: borrowing ServiceGrant, over link: LinkReport, _ events: borrowing Receiver<NetworkEvent>
    ) async throws(ChannelError) {
        guard var stack = NetworkStack(link: link, grant: grant) else {
            return
        }

        var transmitting = 0

        while true {
            let now = MonotonicInstant(nanoseconds: grant.clock.now().nanoseconds)

            while transmitting < transmitCount,
                let transmission = stack.next(now, takesSegments: transmitting < segmentTransmitCount)
            {
                try await send(transmission, from: stack, grant)
                transmitting += 1
            }

            // With every place taken only a receipt lets more go, and no deadline does.
            let deadline =
                transmitting < transmitCount
                ? stack.deadline(takesSegments: transmitting < segmentTransmitCount) : nil
            var next = try await events.receive(until: deadline, on: grant.clock)
            let arrival = MonotonicInstant(nanoseconds: grant.clock.now().nanoseconds)
            var remaining = batchSize

            while let event = next.take() {
                switch event.first {
                case .frame:
                    guard let frame = event.second, let reply = stack.receive(frame, now: arrival) else {
                        break
                    }

                    if transmitting < transmitCount {
                        try await send(reply, from: stack, grant)
                        transmitting += 1
                    } else {
                        stack.progress.dropped &+= 1
                    }

                case .receipt(let report):
                    guard report.accepted, transmitting > 0 else {
                        return
                    }

                    transmitting -= 1
                    stack.progress.transmitted &+= 1
                    stack.progress.missed = report.dropped

                case .question:
                    try await grant.progress.send(stack.progress)

                case .closed:
                    return
                }

                remaining -= 1
                next = remaining > 0 ? events.receiveWithoutWaiting() : nil
            }

            stack.serveConnections()
        }
    }

    /// Gives the packet in the stack's output to the driver, whose channel has room for it.
    private static func send(
        _ transmission: Transmission, from stack: borrowing NetworkStack, _ grant: borrowing ServiceGrant
    ) async throws(ChannelError) {
        guard let frame = stack.frame(for: transmission, using: grant.allowance) else {
            throw .closed
        }

        try await grant.output.send(frame)
    }
}
