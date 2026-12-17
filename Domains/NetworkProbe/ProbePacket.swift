import Ethernet
import NetworkLink
import someOS

/// Independent of the Python peer. The NIC address selects the run, the next two bytes
/// select the round, and the reply transforms every payload octet.
public enum ProbePacket {
    private static let peer: UInt64 = 0x0254_0012_3401

    /// IEEE local experimental EtherType 1 (IANA IEEE 802 numbers).
    private static let protocolNumber: UInt16 = 0x88b5

    static func length(_ sequence: Int) -> Int {
        // Longer runs than the pool force short packets onto previously full pages.
        if (1...16).contains(sequence) { return 1514 }
        if (17...32).contains(sequence) { return 60 }
        return sequence.isMultiple(of: 2) ? 60 : 1514
    }

    static func write(_ bytes: inout MutableSpan<UInt8>, sequence: Int, address: UInt64) {
        EthernetFrame.writeHeader(to: &bytes, destination: peer, source: address, type: protocolNumber)

        for index in 14..<length(sequence) {
            bytes[index] = octet(index, sequence, address) ^ 0x5a
        }
    }

    /// Check the entire message page including the region outside the advertised frame.
    public static func matches(_ frame: borrowing LinkFrame, sequence: Int, address: UInt64) -> Bool {
        guard frame.first.offset == 0, frame.first.length == length(sequence),
            frame.second.byteCount == PageBuffer.pageByteCount
        else { return false }

        return frame.second.withBytes { bytes in
            guard let header = EthernetFrame.header(bytes), header.destination == address, header.source == peer,
                header.type == protocolNumber
            else { return false }

            for index in 14..<length(sequence) where bytes[index] != octet(index, sequence, address) {
                return false
            }

            for index in length(sequence)..<bytes.count where bytes[index] != 0 { return false }

            return true
        }
    }

    private static func octet(_ index: Int, _ sequence: Int, _ address: UInt64) -> UInt8 {
        if index == 14 { return UInt8(truncatingIfNeeded: sequence >> 8) }
        if index == 15 { return UInt8(truncatingIfNeeded: sequence) }
        return UInt8(truncatingIfNeeded: index * 17 + sequence * 31 + Int(address & 255))
    }
}
