import KeyboardLayout
import someOS

/// A keyboard on virtio-input eventq. The separate status queue (LEDs) stays idle.
public enum Keyboard: DomainProgram {
    public static let name: StaticString = "keyboard"

    /// One page per outstanding request. A key and its synchronization event need two buffers.
    public static let allowancePages = 32

    /// A fixed slot in submission order, reused for the lifetime of the domain.
    struct Word {
        let type: UInt16
        let code: UInt16
        let value: Int32
        let byte: UInt8?

        init(_ data: Span<UInt8>, layout: inout USKeyboard) {
            type = UInt16(data[0]) | UInt16(data[1]) << 8
            code = UInt16(data[2]) | UInt16(data[3]) << 8
            let low = UInt32(data[4]) | UInt32(data[5]) << 8
            let high = UInt32(data[6]) | UInt32(data[7]) << 8
            value = Int32(bitPattern: low | high << 16)
            byte = layout.receive(data)
        }
    }

    final class Slot {
        /// The page's position in this slot's single-buffer chain.
        private var part: ChainBuffer?

        /// The domain has given the page up until it collects this request.
        private var pending: VirtioRequest?

        /// Only the first event-sized slice of a page is writable by the keyboard.
        func submit(_ page: consuming PageBuffer, to device: borrowing VirtioDevice) throws(VirtioError) {
            var chain = VirtioWritableChain()
            let buffer = chain.add(page)
            chain.deviceWrites(buffer, bytes: 0..<USKeyboard.eventSize)
            part = buffer
            pending = try device.submit(chain)
        }

        /// Replenish the queue before waiting for a slow console. Never read a short event.
        func collect(on device: borrowing VirtioDevice, layout: inout USKeyboard) async throws(VirtioError) -> Word? {
            guard let request = pending.take(), let part else {
                preconditionFailure("an input slot must be submitted before collection")
            }
            var used = try await request.completion()
            let page = used.take(part)
            var word: Word?
            if used.writtenByteCount == USKeyboard.eventSize {
                word = page.withBytes { Word($0.extracting(first: USKeyboard.eventSize), layout: &layout) }
            }
            try submit(page, to: device)
            return word
        }
    }

    /// QEMU consumes event buffers in posting order. Wait on the oldest outstanding request.
    public static func run(_ grant: borrowing KeyboardGrant) async {
        var slots: [Slot] = []
        var layout = USKeyboard()
        for _ in 0..<allowancePages {
            let slot = Slot()
            guard let page = try? grant.allowance.take(pages: 1) else { return }
            do {
                try slot.submit(page, to: grant.device)
            } catch {
                return
            }
            slots.append(slot)
        }

        do throws(ChannelError) {
            try await grant.output.send(.ready)
            while true {
                for slot in slots {
                    let byte: UInt8?
                    do throws(VirtioError) {
                        byte = try await slot.collect(on: grant.device, layout: &layout)?.byte
                    } catch {
                        return
                    }
                    if let byte { try await grant.output.send(.byte(byte)) }
                }
            }
        } catch {
            // The console closed. Ending the domain returns all outstanding pages after reset.
            return
        }
    }
}
