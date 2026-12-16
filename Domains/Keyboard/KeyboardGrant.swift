import someOS

/// The input queue, its receive pages and a single channel to the console.
public struct KeyboardGrant: ~Copyable, Sendable {
    let device: VirtioDevice
    let allowance: PageAllowance
    let output: Sender<KeyboardEvent>

    /// Grants no access to the console device itself.
    public init(
        device: consuming VirtioDevice,
        allowance: consuming PageAllowance,
        output: consuming Sender<KeyboardEvent>
    ) {
        self.device = device
        self.allowance = allowance
        self.output = output
    }
}
