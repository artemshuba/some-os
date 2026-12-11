/// Why a region cannot serve a driver.
public enum MMIOError: Error, Equatable {
    /// The region is shorter than the device's register block. The device was not touched; the
    /// caller reports the device as unusable and goes on without it.
    case regionTooSmall(requiredByteCount: UInt64, actualByteCount: UInt64)
}
