import KeyboardLayout
import someOS

/// A keyboard on virtio-input eventq. The separate status queue (LEDs) stays idle.
public enum Keyboard: DomainProgram {
    public static let name: StaticString = "keyboard"

    /// One page per outstanding request. A key and its synchronization event need two buffers.
    public static let allowancePages = 32

    /// A fixed slot in submission order, reused for the lifetime of the domain.
    private final class Slot {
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
        func collect(on device: borrowing VirtioDevice, layout: inout USKeyboard) async throws(VirtioError) -> UInt8? {
            guard let request = pending.take(), let part else {
                preconditionFailure("an input slot must be submitted before collection")
            }
            var used = try await request.completion()
            let page = used.take(part)
            var byte: UInt8?
            if used.writtenByteCount == USKeyboard.eventSize {
                byte = page.withBytes { layout.receive($0.extracting(first: USKeyboard.eventSize)) }
            }
            try submit(page, to: device)
            return byte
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
                        byte = try await slot.collect(on: grant.device, layout: &layout)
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
