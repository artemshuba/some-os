/// Prints the name and version of the system that runs it, as `ProcessInfo` gives them.
@main
struct Version {
    static func main() {
        let info = ProcessInfo.processInfo
        print("\(info.operatingSystemName) \(info.operatingSystemVersionString)")
    }
}
