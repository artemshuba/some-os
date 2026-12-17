import Ethernet
import Testing

struct VirtioNetHeaderTests {
    @Test func aShortEthernetHeaderNeverReachesTheClient() {
        var bytes = [UInt8](repeating: 0, count: 4096)
        bytes[10] = 1

        for written in [-1, 0, 11, 12, 25, 1527, 4096, Int.max] {
            #expect(VirtioNetHeader.length(bytes.span, written: written) == nil)
        }

        #expect(VirtioNetHeader.length(bytes.span, written: 26) == 14)
        #expect(VirtioNetHeader.length(bytes.span, written: 1526) == 1514)
    }

    @Test func onlyAnUntouchedMarkerOrOneBufferIsAccepted() {
        var bytes = [UInt8](repeating: 0, count: 72)
        var span = bytes.mutableSpan
        VirtioNetHeader.prepareReceive(&span)
        #expect(VirtioNetHeader.length(bytes.span, written: 72) == 60)

        for count: UInt8 in [0, 2, 255] {
            bytes[10] = count
            bytes[11] = 0
            #expect(VirtioNetHeader.length(bytes.span, written: 72) == nil)
        }

        bytes[10] = 1
        for field in [0, 1, 11] {
            bytes[field] = 1
            #expect(VirtioNetHeader.length(bytes.span, written: 72) == nil)
            bytes[field] = 0
        }
    }

    @Test func reuseAfterALongFrameLeavesTheMessageTailClean() {
        var source = [UInt8](repeating: 0xab, count: 4096)
        var long = [UInt8](repeating: 0, count: 4096)
        var short = long
        var first = long.mutableSpan
        VirtioNetHeader.deliver(source.span, length: 1514, into: &first)
        for index in 12..<72 { source[index] = 0x17 }
        var second = short.mutableSpan
        VirtioNetHeader.deliver(source.span, length: 60, into: &second)

        #expect(long.prefix(1514).allSatisfy { $0 == 0xab })
        #expect(short.prefix(60).allSatisfy { $0 == 0x17 })
        #expect(short.dropFirst(60).allSatisfy { $0 == 0 })
    }

    @Test func theTransmitHeaderIsClearedEvenOnReuse() {
        var bytes = [UInt8](repeating: 0xff, count: 4096)
        let source = Array(UInt8(0)...63)
        var span = bytes.mutableSpan
        let sent = VirtioNetHeader.transmit(source.span, offset: 4, length: 60, into: &span)

        #expect(sent == 72)
        #expect(bytes.prefix(12).allSatisfy { $0 == 0 })
        #expect(bytes[12..<72].elementsEqual(source.dropFirst(4)))
        #expect(bytes[72] == 0xff)
    }
}
