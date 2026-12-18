/// The numbers of a version of the operating system, as `ProcessInfo.operatingSystemVersion` gives them
/// and `ProcessInfo.isOperatingSystemAtLeast(_:)` takes them. The names and types are Foundation's.
/// Nothing of Foundation's binary interface is promised.
public struct OperatingSystemVersion: Sendable {
    public var majorVersion: Int
    public var minorVersion: Int
    public var patchVersion: Int

    /// The version 0.0.0, which every system is at least.
    public init() {
        self.init(majorVersion: 0, minorVersion: 0, patchVersion: 0)
    }

    /// The version `majorVersion.minorVersion.patchVersion`.
    public init(majorVersion: Int, minorVersion: Int, patchVersion: Int) {
        self.majorVersion = majorVersion
        self.minorVersion = minorVersion
        self.patchVersion = patchVersion
    }
}
