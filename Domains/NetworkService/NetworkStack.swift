import Ethernet
import IPv4
import NetworkLink
import someOS

/// The service's single owner finishes all reads of a message before starting TX.
struct NetworkStack: ~Copyable {
    /// Frames accepted, discarded or sent since the readiness report.
    var progress = NetworkProgress()

    private var interface: IPv4Interface
    private var output = Array(repeating: UInt8(0), count: IPv4Interface.maximumTransmissionUnit)

    /// Rejects a mismatched link or invalid static configuration before the first tick.
    init?(link: LinkReport, grant: borrowing ServiceGrant) {
        guard link.accepted, link.maximumBytes == EthernetFrame.maximumBytes,
            let mac = HardwareAddress(rawValue: link.address),
            let configuration = InterfaceConfiguration(
                hardwareAddress: mac, address: grant.address, prefixLength: grant.prefixLength, gateway: grant.gateway),
            let limits = InterfaceLimits()
        else { return nil }

        interface = IPv4Interface(configuration: configuration, limits: limits)
    }

    /// Consumes the message page and leaves an immediate reply, if any, in the output buffer.
    mutating func receive(_ frame: consuming LinkFrame, now: MonotonicInstant) -> Transmission? {
        progress.received &+= 1
        let range = frame.first
        return frame.second.withBytes { bytes in
            guard EthernetFrame.fits(offset: range.offset, length: range.length, capacity: bytes.count) else {
                return drop()
            }

            let data = bytes.extracting(range.offset..<(range.offset + range.length))
            let local = interface.configuration.hardwareAddress
            guard let header = EthernetFrame.header(data),
                header.destination == local.rawValue || header.destination == HardwareAddress.broadcast.rawValue,
                let source = HardwareAddress(rawValue: header.source), source.isStation, source != local,
                let kind = LinkProtocol(rawValue: header.type)
            else { return drop() }

            let packet = data.extracting(EthernetFrame.headerBytes..<data.count)
            return receive(packet, as: kind, broadcast: header.destination != local.rawValue, now: now)
        }
    }

    /// Whether a pending resolution needs work even if the driver delivered no frames.
    func isDue(_ now: MonotonicInstant) -> Bool {
        guard let deadline = interface.nextDeadline else { return false }
        return now >= deadline
    }

    /// Replaces the output with the next ready packet, if any.
    mutating func next(_ now: MonotonicInstant) -> Transmission? {
        var buffer = output.mutableSpan
        return interface.nextTransmission(into: &buffer, now: now)
    }

    /// Copies exactly the pending packet into a fresh transferable message.
    func frame(for transmission: Transmission, using allowance: borrowing PageAllowance) -> LinkFrame? {
        guard var page = try? allowance.take(pages: 1) else { return nil }
        page.withMutableBytes { bytes in
            EthernetFrame.writeHeader(
                to: &bytes, destination: transmission.destination.rawValue,
                source: interface.configuration.hardwareAddress.rawValue, type: transmission.linkProtocol.rawValue)

            for index in 0..<transmission.byteCount {
                bytes[EthernetFrame.headerBytes + index] = output[index]
            }
        }

        // A fresh message page is zeroed, including all padding after the packet.
        let length = max(60, EthernetFrame.headerBytes + transmission.byteCount)
        return Pair(FrameRange(length: length), page)
    }

    private mutating func receive(
        _ packet: Span<UInt8>, as kind: LinkProtocol, broadcast: Bool, now: MonotonicInstant
    ) -> Transmission? {
        var buffer = output.mutableSpan

        switch interface.receive(packet, as: kind, groupAddressed: broadcast, into: &buffer, now: now) {
        case .consumed:
            return nil
        case .dropped:
            return drop()
        case .reply(let transmission):
            return transmission
        case .datagram(let datagram):
            guard datagram.destination.address == interface.configuration.address,
                datagram.destination.port == 7, datagram.source.port != 0
            else { return drop() }

            let payload = packet.extracting(datagram.payload)

            let outcome = interface.send(
                payload, from: datagram.destination.port, to: datagram.source, into: &buffer, now: now)

            switch outcome {
            case .transmit(let transmission):
                return transmission
            case .held:
                return nil
            case .refused:
                return drop()
            }
        }
    }

    private mutating func drop() -> Transmission? {
        progress.dropped &+= 1
        return nil
    }
}
