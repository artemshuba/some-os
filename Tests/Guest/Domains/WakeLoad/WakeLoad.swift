import someOS

/// Keep one entropy request outstanding until the boot thread stops the domain.
/// Any early exit is a failed load generator, including a short completion.
public enum WakeLoad: DomainProgram {
    /// The entropy queue and enough credit to reuse one page.
    public struct Grant: ~Copyable, Sendable {
        let device: VirtioDevice
        let allowance: PageAllowance

        /// The boot hands this domain the only active device.
        public init(device: consuming VirtioDevice, allowance: consuming PageAllowance) {
            self.device = device
            self.allowance = allowance
        }
    }

    /// The domain has no console or other clients.
    public static let name: StaticString = "wake load"

    /// A stop resets the device before returning any in-flight page.
    public static func run(_ grant: borrowing Grant) async {
        guard var page = try? grant.allowance.take(pages: 1) else { return }

        while true {
            var chain = VirtioWritableChain()
            let size = page.byteCount
            let whole = chain.add(page)
            chain.deviceWrites(whole, bytes: 0..<size)

            guard var used = try? await grant.device.submit(chain).completion() else { return }
            page = used.take(whole)
            guard used.writtenByteCount == size else { return }
        }
    }
}
