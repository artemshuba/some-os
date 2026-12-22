import Support
import Testing

/// How a box's registers decode into a request, and which are refused before any capability is
/// looked at.
struct TrapCallTests {
    @Test func writeTakesAHandleAndABuffer() throws {
        let call = try TrapCall(number: 1, x0: 3, x1: 0x80_0000_1000, x2: 12)

        #expect(
            call == .write(handle: 3, buffer: VirtualAddress(0x80_0000_1000)..<VirtualAddress(0x80_0000_100C)))
    }

    @Test func exitCarriesASignedStatus() throws {
        #expect(try TrapCall(number: 2, x0: UInt64(bitPattern: -1), x1: 0, x2: 0) == .exit(status: -1))
    }

    @Test func growHeapTakesAPageCount() throws {
        #expect(try TrapCall(number: 3, x0: 4, x1: 0, x2: 0) == .growHeap(pageCount: 4))
    }

    @Test func readTakesAHandleAndABuffer() throws {
        let call = try TrapCall(number: 4, x0: 3, x1: 0x80_0000_1000, x2: 64)

        #expect(call == .read(handle: 3, buffer: VirtualAddress(0x80_0000_1000)..<VirtualAddress(0x80_0000_1040)))
    }

    @Test func anUnknownNumberIsRefused() {
        #expect(throws: TrapError.unknownCall) { try TrapCall(number: 0, x0: 0, x1: 0, x2: 0) }
        #expect(throws: TrapError.unknownCall) { try TrapCall(number: 5, x0: 0, x1: 0, x2: 0) }
        #expect(throws: TrapError.unknownCall) { try TrapCall(number: 99, x0: 0, x1: 0, x2: 0) }
    }

    @Test func aBufferThatWrapsTheAddressSpaceIsRefused() {
        #expect(throws: TrapError.badAddress) { try TrapCall(number: 1, x0: 1, x1: .max, x2: 2) }
        #expect(throws: TrapError.badAddress) { try TrapCall(number: 4, x0: 3, x1: .max, x2: 2) }
    }

    @Test func aRefusalIsItsCodeNegated() {
        #expect(TrapError.badHandle.registerValue == UInt64(bitPattern: -2))
    }
}
