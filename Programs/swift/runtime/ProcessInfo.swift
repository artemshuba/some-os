/// What a Swift program in a box can learn about the system that runs it. The names and types are
/// Foundation's, and `operatingSystemName` is someOS's own. Nothing else of Foundation is provided,
/// neither its binary interface nor localization.
///
/// A port of Foundation replaces this type and ``OperatingSystemVersion`` here, in the programs'
/// runtime, keeps `operatingSystemName` as an extension, and reads the same `RunningSystem`. One
/// build has one owner of each name, and the kernel and the host tests know neither.
///
/// - Context: The program's one thread. The instance is made on first use and lives as long as the
///   program. It allocates its strings once, when it is made.
public final class ProcessInfo: Sendable {
    /// The program's one instance.
    public static let processInfo = ProcessInfo()

    /// The system's name, `someOS`. Not in Foundation.
    public let operatingSystemName: String

    /// The system's version for display, suffix included, as `0.1.0-dev`. Programs compare
    /// ``operatingSystemVersion`` instead of reading the numbers from this text.
    public let operatingSystemVersionString: String

    /// The numbers of the system's version, without its suffix: 0.1.0 for `0.1.0-dev`.
    public let operatingSystemVersion: OperatingSystemVersion

    private init() {
        let version = RunningSystem.version
        let number: VersionNumber

        // The host tests read the version the system is built with, so this traps only in an image
        // built without them.
        do {
            number = try VersionNumber(parsing: version.utf8)
        } catch {
            preconditionFailure("the system's version is not N.N.N or N.N.N-suffix")
        }

        operatingSystemName = RunningSystem.name
        operatingSystemVersionString = version
        operatingSystemVersion = OperatingSystemVersion(
            majorVersion: number.major, minorVersion: number.minor, patchVersion: number.patch)
    }

    /// Whether the system's version is `version` or a later one. The numbers are compared in order,
    /// so 1.10.3 is at least 1.9.9, and the suffix does not count: 0.1.0-dev is at least 0.1.0.
    public func isOperatingSystemAtLeast(_ version: OperatingSystemVersion) -> Bool {
        Self.number(of: operatingSystemVersion).isAtLeast(Self.number(of: version))
    }

    private static func number(of version: OperatingSystemVersion) -> VersionNumber {
        VersionNumber(major: version.majorVersion, minor: version.minorVersion, patch: version.patchVersion)
    }
}
