import ShellSession
import Testing

struct ShellSessionTests {
    @Test func boundedExchange() {
        #expect(ShellLimits.inbox == 1)
        #expect(ShellLimits.outbox == 16)
        var bytes = ShellBytes()
        #expect(bytes.count == 0)
        for index in 0..<64 {
            let accepted = bytes.append(UInt8(index))
            #expect(accepted)
        }
        #expect(bytes.isFull)
        let overflow = bytes.append(255)
        #expect(!overflow)
        #expect(bytes.count == 64)
        for index in 0..<64 { #expect(bytes[index] == UInt8(index)) }
    }

    @Test func messagesHaveNoReferences() {
        func requireValue<T: BitwiseCopyable & Sendable>(_ type: T.Type) {}
        requireValue(ShellInput.self)
        requireValue(ShellOutput.self)
        #expect(MemoryLayout<ShellInput>.stride <= 80)
        #expect(MemoryLayout<ShellOutput>.stride <= 128)
    }
}
