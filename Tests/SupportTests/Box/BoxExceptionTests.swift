import Support
import Testing

/// How a box's syndrome decodes, pinned to `ESR_EL1` values QEMU reports, and how a fault reads.
struct BoxExceptionTests {
    /// A sink that keeps the text written to it.
    private struct Recorder: ByteSink {
        var bytes: [UInt8] = []

        var text: String {
            String(decoding: bytes, as: UTF8.self)
        }

        mutating func write(_ byte: UInt8) {
            bytes.append(byte)
        }
    }

    /// Where a box's code is: the start of its region.
    private static let pc: UInt64 = 0x80_0000_0010

    @Test func aSupervisorCallIsACall() {
        // EC 0x15, IL set, imm16 0.
        #expect(BoxException(syndrome: 0x5600_0000, faultAddress: 0, programCounter: Self.pc) == .call)
    }

    @Test func aWriteToAKernelPageIsAWriteFaultAtThatAddress() {
        // EC 0x24, IL, WnR, DFSC permission fault at level 3.
        let exception = BoxException(syndrome: 0x9200_004F, faultAddress: 0x4020_0000, programCounter: Self.pc)

        #expect(exception == .fault(BoxFault(kind: .write, address: 0x4020_0000, programCounter: Self.pc)))
    }

    @Test func anAbortWhoseAddressIsNotValidHasNone() {
        // EC 0x24 with FnV set.
        let exception = BoxException(syndrome: 0x9200_0407, faultAddress: 0xDEAD, programCounter: Self.pc)

        #expect(exception == .fault(BoxFault(kind: .read, address: nil, programCounter: Self.pc)))
    }

    @Test func fetchingDataIsAnExecuteFault() {
        // EC 0x20, IFSC permission fault at level 3.
        let exception = BoxException(
            syndrome: 0x8200_000F, faultAddress: 0x80_0000_1000, programCounter: 0x80_0000_1000)

        #expect(exception == .fault(BoxFault(kind: .execute, address: 0x80_0000_1000, programCounter: 0x80_0000_1000)))
    }

    @Test func anUnknownClassIsKeptForTheReport() {
        // EC 0x18, a trapped system register access.
        #expect(
            BoxException(syndrome: 0x6200_0000, faultAddress: 0, programCounter: Self.pc)
                == .fault(BoxFault(kind: .other(exceptionClass: 0x18), address: nil, programCounter: Self.pc)))
    }

    @Test func aFaultReadsAsWhatAndWhere() {
        var recorder = Recorder()
        BoxFault(kind: .write, address: 0x4020_0000, programCounter: Self.pc).write(to: &recorder)

        #expect(recorder.text == "write at 0x0000000040200000")
    }

    @Test func aFaultWithNoAddressNamesThePc() {
        var recorder = Recorder()
        BoxFault(kind: .undefinedInstruction, address: nil, programCounter: Self.pc).write(to: &recorder)

        #expect(recorder.text == "undefined instruction at 0x0000008000000010")
    }
}
