import Drivers
import Support

/// A device's register window, as the kernel holds it for a driver domain: the right to the
/// registers, which a `DeviceRegisters` capability's slot reaches.
///
/// The domain makes its accesses itself, at the window's own addresses; the kernel only keeps the
/// window claimed while a slot reaches it, so no other domain is given it.
///
/// - Context: Thread, as kernel code.
final class DeviceWindow {
    /// The registers.
    private let window: RegisterWindow

    /// Where the registers start, the address a domain reaches them at.
    var base: UInt {
        UInt(window.addresses.lowerBound.rawValue)
    }

    /// The window's size in bytes.
    var byteCount: Int {
        Int(window.addresses.upperBound.rawValue - window.addresses.lowerBound.rawValue)
    }

    /// The kernel's hold on `window`.
    init(_ window: consuming RegisterWindow) {
        self.window = window
    }
}
