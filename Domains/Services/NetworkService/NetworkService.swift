import IPv4
import NetworkLink
import TCP
import Transport
import someOS

/// The host's end of the network: ARP, ICMP Echo and the UDP echo service on one link, and TCP streams
/// for servers in other domains.
///
/// One task owns the interface, the connections and the streams. It waits on one channel for frames,
/// receipts, questions and what servers ask, until the nearest deadline of a request or a connection,
/// and waits for nothing else: what it sends always has room.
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

    /// Room for every frame and receipt there can be, with a question and the two ends of the link.
    private static let linkEventCapacity = 16

    /// Room for grants for ports, and for the offers of their listeners.
    private static let listenerEventCapacity = 4

    /// Runs until the link closes.
    public static func run(_ grant: borrowing ServiceGrant) async {
        guard let ports = try? await grant.ports.receive() else {
            return
        }

        let receipts = ports.first.second

        guard let ready = try? await receipts.receive(),
            let events = try? makeChannel(of: NetworkEvent.self, capacity: eventCapacity(for: grant.transport)),
            let sink = try? EventSink(events.first),
            let frameRelay = try? FrameRelay(ports.first.first, events.first),
            let receiptRelay = try? ReceiptRelay(receipts, events.first),
            let questionRelay = try? QuestionRelay(ports.second.first, events.first)
        else {
            return
        }

        let grantRelay = GrantRelay(ports.second.second, sink)
        let incoming = events.second

        await withDiscardingTaskGroup { group in
            group.addTask { await frameRelay.listen() }
            group.addTask { await receiptRelay.listen() }
            group.addTask { await questionRelay.listen() }
            group.addTask { await grantRelay.listen() }

            if var stack = NetworkStack(link: ready, grant: grant, sink: sink) {
                try? await serve(&stack, grant, incoming)
                await stack.endStreams()
            }

            group.cancelAll()
        }
    }

    /// How many events can wait for the main task: one from the relay of each stream as well. Beyond the
    /// most a channel holds, relays may wait for room.
    private static func eventCapacity(for transport: TransportSettings?) -> Int {
        let streamCount = transport?.limits.connectionCount ?? 0
        return min(maximumChannelCapacity, linkEventCapacity + listenerEventCapacity + streamCount)
    }

    /// Sends what there is to send, waits, takes a batch of events, and starts over.
    private static func serve(
        _ stack: inout NetworkStack, _ grant: borrowing ServiceGrant, _ events: borrowing Receiver<NetworkEvent>
    ) async throws(ChannelError) {
        var transmitting = 0

        while true {
            await stack.awaitRetiredRelays()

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
                guard try await take(event, into: &stack, grant, transmitting: &transmitting, at: arrival) else {
                    return
                }

                remaining -= 1
                next = remaining > 0 ? events.receiveWithoutWaiting() : nil
            }

            stack.serveStreams()
        }
    }

    /// Has the stack take `event`, which came at `arrival`. Returns false when the service is over: the
    /// driver is gone or refused a frame.
    private static func take(
        _ event: consuming NetworkEvent, into stack: inout NetworkStack, _ grant: borrowing ServiceGrant,
        transmitting: inout Int, at arrival: MonotonicInstant
    ) async throws(ChannelError) -> Bool {
        var event = event

        switch event.first {
        case .frame(let range):
            guard let page = event.second.first.take(), let reply = stack.receive(Pair(range, page), now: arrival)
            else {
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
                return false
            }

            transmitting -= 1
            stack.progress.transmitted &+= 1
            stack.progress.missed = report.dropped

        case .question:
            try await grant.progress.send(stack.progress)

        case .closed:
            return false

        case .listener, .offer, .listenerClosed, .request, .streamClosed:
            stack.serve(event)
        }

        return true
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
