/// Prints what `ProcessInfo` says about the system: its name and version for display, the numbers of
/// that version, and whether versions compare with it as they should.
///
/// `ApplicationsDemonstration` writes these lines to the boot log, where the boot test compares the
/// first two with `SystemIdentity.swift`. The program knows no version of its own.
@main
struct Identity {
    static func main() {
        let info = ProcessInfo.processInfo
        let version = info.operatingSystemVersion
        print("\(info.operatingSystemName) \(info.operatingSystemVersionString)")
        print("\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)")

        let failures = failedChecks(of: info)
        print(failures.isEmpty ? "checks: as expected" : "checks failed:\(failures)")
    }

    /// The names of the checks `info` fails, each after a space; empty when it passes them all.
    private static func failedChecks(of info: ProcessInfo) -> String {
        let version = info.operatingSystemVersion
        let major = version.majorVersion
        let minor = version.minorVersion
        let patch = version.patchVersion

        // One instance however often it is asked for; the version itself and every earlier one, where a
        // later part never outweighs an earlier one; and no later one, whichever part is later.
        let checks: [(name: String, passed: Bool)] = [
            ("shared", ProcessInfo.processInfo === info),
            ("itself", info.isOperatingSystemAtLeast(version)),
            ("zero", info.isOperatingSystemAtLeast(OperatingSystemVersion())),
            ("earlier minor", minor == 0 || info.isOperatingSystemAtLeast(at(major, minor - 1, .max))),
            ("earlier major", major == 0 || info.isOperatingSystemAtLeast(at(major - 1, .max, .max))),
            ("next patch", patch == .max || !info.isOperatingSystemAtLeast(at(major, minor, patch + 1))),
            ("next minor", minor == .max || !info.isOperatingSystemAtLeast(at(major, minor + 1, 0))),
            ("next major", major == .max || !info.isOperatingSystemAtLeast(at(major + 1, 0, 0))),
        ]
        var failures = ""

        for check in checks where !check.passed {
            failures += " " + check.name
        }

        return failures
    }

    private static func at(_ major: Int, _ minor: Int, _ patch: Int) -> OperatingSystemVersion {
        OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch)
    }
}
