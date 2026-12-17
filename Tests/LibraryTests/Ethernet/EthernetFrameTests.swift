import Ethernet
import Testing

struct EthernetFrameTests {
    @Test func wireOrderIsIndependentOfTheHost() {
        var bytes = [UInt8](repeating: 0, count: 14)
        var span = bytes.mutableSpan
        EthernetFrame.writeHeader(
            to: &span, destination: 0x0102_0304_0506, source: 0x1020_3040_5060, type: 0x88b5)
        let header = EthernetFrame.header(bytes.span)

        #expect(bytes == [1, 2, 3, 4, 5, 6, 16, 32, 48, 64, 80, 96, 0x88, 0xb5])
        #expect(header?.destination == 0x0102_0304_0506)
        #expect(header?.source == 0x1020_3040_5060)
        #expect(header?.type == 0x88b5)
    }

    @Test func aRangeCannotWrapOrEscapeTheMessagePage() {
        #expect(EthernetFrame.fits(offset: 1, length: 14, capacity: 15))
        #expect(!EthernetFrame.fits(offset: -1, length: 60, capacity: 4096))
        #expect(!EthernetFrame.fits(offset: Int.max, length: 60, capacity: 4096))
        #expect(!EthernetFrame.fits(offset: 0, length: Int.max, capacity: 4096))
        #expect(!EthernetFrame.fits(offset: 0, length: 1515, capacity: 4096))
    }
}
