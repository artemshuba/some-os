import Support
import Testing

struct NetworkLayoutTests {
    @Test func noMACAndUnstableConfigurationNeverYieldAnAddress() {
        var generation: UInt32 = 0
        var offsets: [Int] = []

        func address(_ offered: UInt64) -> UInt64? {
            NetworkLayout.address(
                offered: offered, attempts: 2, generation: { generation },
                read: { index in
                    offsets.append(index)
                    generation += 1
                    return UInt8(index)
                })
        }

        #expect(address(0) == nil)
        #expect(offsets.isEmpty)
        #expect(address(1 << 5) == nil)
        #expect(offsets == Array(0..<6) + Array(0..<6))
    }

    @Test func aGenerationChangeRestartsAtTheFirstByte() {
        var reads = 0
        let address = NetworkLayout.address(
            offered: 1 << 5, attempts: 2, generation: { reads < 3 ? 0 : 1 },
            read: { index in
                reads += 1
                return reads <= 6 ? 0xff : UInt8(index + 1)
            })

        #expect(reads == 12)
        #expect(address == 0x0102_0304_0506)
    }

    @Test func bothDirectionsRequireOneOrdinaryPageAndTheRightAccess() {
        let rx = ChainSegment(buffer: 0, offset: 0, byteCount: 4096, deviceWrites: true)
        let tx = ChainSegment(buffer: 0, offset: 0, byteCount: 72, deviceWrites: false)
        let short = ChainSegment(buffer: 0, offset: 0, byteCount: 1526, deviceWrites: true)

        func accepts(_ segments: [ChainSegment], receiving: Bool) -> Bool {
            NetworkLayout.accepts(receiving: receiving, segments: segments, bufferCount: 1, pageBytes: 4096)
        }

        #expect(accepts([rx], receiving: true))
        #expect(accepts([tx], receiving: false))
        #expect(!accepts([rx], receiving: false))
        #expect(!accepts([tx], receiving: true))
        #expect(!accepts([short], receiving: true))
        #expect(!accepts([tx, rx], receiving: true))
        #expect(!accepts([], receiving: false))
    }
}
