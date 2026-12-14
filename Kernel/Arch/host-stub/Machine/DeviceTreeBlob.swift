import Support

/// The stub of `DeviceTreeBlob` (`Kernel/Arch/aarch64/Machine/DeviceTreeBlob.swift`): its public interface, which
/// runs nothing. The check of the hosted seam builds against it; see that file for what each
/// member means.
public struct DeviceTreeBlob: ByteSource {
    public let byteCount: Int

    public func byte(at offset: Int) -> UInt8 {
        notHosted()
    }
}
